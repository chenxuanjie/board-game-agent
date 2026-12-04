import importlib.util
import io
import json
from pathlib import Path
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import MagicMock, patch
import urllib.error

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
spec = importlib.util.spec_from_file_location("ghcr_web", ROOT / "scripts/ghcr_web_release.py")
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)
delivery_spec = importlib.util.spec_from_file_location("write_delivery", ROOT / "scripts/write-ghcr-delivery.py")
delivery = importlib.util.module_from_spec(delivery_spec)
delivery_spec.loader.exec_module(delivery)


class GhcrWebTests(unittest.TestCase):
    def test_build_only_delivery_accepts_unpushed_images_and_has_no_deployment_compose(self):
        source = "a" * 40
        labels = {"org.opencontainers.image.revision": source, "org.opencontainers.image.version": "5.0.1+56",
                  "io.board-game-agent.build-inputs": "b" * 64}
        inspect = json.dumps([{"Id": "sha256:" + "c" * 64, "Os": "linux", "Architecture": "amd64",
                               "RepoDigests": [], "Config": {"Labels": labels}}])
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / delivery.LOCK).parent.mkdir(parents=True)
            (root / delivery.LOCK).write_text('{"packages": []}', encoding="utf-8")
            output = root / "output"
            output.mkdir()
            (output / "validation.json").write_text('{"passed": true}', encoding="utf-8")
            args = ["write-ghcr-delivery.py", "--output", str(output), "--build-only", "--web-image",
                    "ghcr.io/example/site:source", "--ai-image", "ghcr.io/example/relay:source"]
            with (patch.object(delivery, "ROOT", root), patch.object(sys, "argv", args),
                  patch.object(delivery, "git", side_effect=lambda _, operation, *rest: source if operation == "rev-parse" else ""),
                  patch.object(delivery, "ai_input_digest", return_value="b" * 64),
                  patch.object(delivery.subprocess, "check_output", return_value=inspect),
                  patch.object(delivery.subprocess, "run") as compose_command, patch("sys.stdout", io.StringIO())):
                delivery.main()
                compose_command.assert_not_called()
            record = json.loads((output / "release.json").read_text(encoding="utf-8"))
            self.assertFalse(record["published"])
            self.assertFalse(record["nasChannelPublished"])
            self.assertNotIn("reference", record["images"]["web"])
            self.assertEqual({path.name for path in output.iterdir()}, {"validation.json", "checksums.sha256", "release.json"})

    def test_registry_rejects_a_frozen_dependency_or_version_mismatch(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "packaging/ci").mkdir(parents=True)
            manifest = (
                "name: board_game_agent\nversion: 5.0.1+56\n"
                "dependencies:\n  app_client:\n    path: ../app_client\n"
                "dependency_overrides:\n  speech_to_text_windows:\n    path: packages/speech_to_text_windows\n"
            )
            (root / "pubspec.yaml").write_text(manifest)
            local_package = root / "packages/speech_to_text_windows"
            local_package.mkdir(parents=True)
            (local_package / "pubspec.yaml").write_text("name: speech_to_text_windows\n")
            descriptor = {"schemaVersion": 1, "appId": "board_game_agent", "batchId": "00000000-0000-4000-8000-000000000001", "versionName": "5.0.1", "buildNumber": 56}
            (root / "release-batch.json").write_text(json.dumps(descriptor))
            (root / release.LOCK).write_text(json.dumps({"packages": [{"name": "app_client", "commit": "b" * 40}]}))
            revisions = {"app_client": "b" * 40, "speech_to_text_windows": "a" * 40}
            frozen = {**descriptor, "state": "frozen", "sourceRevision": "a" * 40, "dependencyRevisions": revisions}
            def git(_, *args):
                return "" if args[0] == "status" else "a" * 40
            with patch.object(release, "git", side_effect=git), patch.object(release, "registry_request", return_value=frozen):
                self.assertEqual(release.verify_batch(root)["buildNumber"], 56)
                for package in revisions:
                    with self.subTest(package=package):
                        frozen["dependencyRevisions"] = {**revisions, package: "c" * 40}
                        with self.assertRaisesRegex(ValueError, "dependencies"):
                            release.verify_batch(root)
                (root / "pubspec.yaml").write_text(manifest.replace("+56", "+57"))
                with self.assertRaisesRegex(ValueError, "version differ"):
                    release.verify_batch(root)

    def test_registry_image_registration_preserves_the_reused_proxy_source(self):
        batch = {"batchId": "00000000-0000-4000-8000-000000000001", "versionName": "5.0.1", "buildNumber": 56, "sourceRevision": "a" * 40}
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "release.json"
            path.write_text(json.dumps({"dirtySource": False, "sourceRevision": "a" * 40, "applicationVersion": "5.0.1+56", "images": {
                "web": {"reference": "ghcr.io/example/web@sha256:" + "c" * 64, "sourceRevision": "a" * 40},
                "webAi": {"reference": "ghcr.io/example/relay@sha256:" + "d" * 64, "sourceRevision": "b" * 40, "reused": True, "inputDigest": "e" * 64}}}))
            with patch.object(release, "verify_batch", return_value=batch), patch.object(release, "registry_request", return_value={}) as request:
                release.register_images(path, "published")
                records = [call.args[2] for call in request.call_args_list]
                self.assertEqual([record["sourceRevision"] for record in records], ["a" * 40, "b" * 40])
                self.assertTrue(records[1]["reused"])
                retry = json.loads(path.read_text())
                retry["images"]["webAi"].update(sourceRevision="a" * 40, reused=True)
                path.write_text(json.dumps(retry))
                release.register_images(path, "published")
                self.assertFalse(request.call_args.args[2]["reused"])

    def test_relay_inputs_ignore_web_edits_and_include_dependency_and_base_changes(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in release.AI_INPUTS:
                target = root / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes((ROOT / name).read_bytes())
            before = release.ai_input_digest(root)
            (root / "web").mkdir()
            (root / "web/index.html").write_text("unrelated Web edit")
            self.assertEqual(release.ai_input_digest(root), before)
            dockerfile = root / "packaging/docker/Dockerfile.ai"
            dockerfile.write_bytes(dockerfile.read_bytes() + b"\n# a new base or build input\n")
            self.assertNotEqual(release.ai_input_digest(root), before)
            (root / "services/web_account/requirements.txt").write_text("httpx==0.0.1\n")
            with self.assertRaisesRegex(ValueError, "dependency lock"):
                release.ai_input_digest(root)

    def test_registry_miss_and_denied_access_are_different(self):
        image = "ghcr.io/example/board-game-agent-web-ai:inputs-" + "a" * 64
        for status in (404, 403):
            token = io.BytesIO(b'{"token":"fixture"}')
            failure = urllib.error.HTTPError("https://ghcr.io", status, "fixture", {}, None)
            with patch.object(release.urllib.request, "urlopen", side_effect=[token, failure]):
                if status == 404:
                    self.assertFalse(release.ai_image_exists(image))
                else:
                    with self.assertRaisesRegex(RuntimeError, "403"):
                        release.ai_image_exists(image)
        response = MagicMock()
        response.__enter__.return_value.status = 200
        with patch.object(release.urllib.request, "urlopen", side_effect=[io.BytesIO(b'{"token":"fixture"}'), response]):
            self.assertTrue(release.ai_image_exists(image))

    def test_compose_has_new_ports_and_no_old_nas_data_dependencies(self):
        web = "ghcr.io/chenxuanjie/board-game-agent@sha256:" + "a" * 64
        relay = "ghcr.io/chenxuanjie/board-game-agent-web-ai@sha256:" + "b" * 64
        text = release.compose(web, relay)
        document = release.yaml.safe_load(text)
        services = document['services']
        self.assertEqual(set(services), {'board-game-agent', 'web-ai'})
        self.assertNotIn('ports', services['web-ai'])
        self.assertEqual(services['board-game-agent']['environment']['APP_SERVICE_UPSTREAM'],
                         'http://192.168.1.55:18280')
        nginx = (ROOT / 'packaging/docker/nginx.conf').read_text()
        self.assertIn('http://web-ai:8000', nginx)
        self.assertIn('proxy_pass ${APP_SERVICE_UPSTREAM}/;', nginx)
        self.assertEqual(document["services"]["board-game-agent"]["ports"], ["8083:8080"])
        self.assertEqual(document["services"]["web-ai"]["environment"]["WEB_PUBLIC_ORIGIN"], "https://cznas.pp.ua:8084")
        self.assertNotIn("18887", text)
        self.assertNotIn("web-account", text)
        self.assertNotIn("volumes", text)
        self.assertNotIn("${", text)
        self.assertNotIn("build:", text)
        channel = release.yaml.safe_load(release.nas_compose())
        channel["services"]["board-game-agent"]["image"] = web
        channel["services"]["web-ai"]["image"] = relay
        self.assertEqual(document, channel)

    def test_renderer_accepts_an_unrelated_static_project_and_rejects_wrong_images(self):
        template = """\
name: sample-site
services:
  site:
    image: ghcr.io/example/sample-site:nas
    platform: linux/arm64
    pull_policy: always
    ports: ['8091:80']
"""
        reference = "ghcr.io/example/sample-site@sha256:" + "a" * 64
        rendered = release.yaml.safe_load(release.render_compose(template, {"site": reference}))
        original = release.yaml.safe_load(template)
        original["services"]["site"]["image"] = reference
        self.assertEqual(rendered, original)
        for references in ({}, {"site": reference.replace("sample-site", "other-site")}):
            with self.assertRaises(ValueError):
                release.render_compose(template, references)

    def test_reusable_nas_compose_tracks_both_images_without_changing_ports(self):
        text = release.nas_compose()
        document = release.yaml.safe_load(text)
        services = document["services"]
        self.assertEqual(services["board-game-agent"]["image"], "ghcr.io/chenxuanjie/board-game-agent:nas")
        self.assertEqual(services["web-ai"]["image"], "ghcr.io/chenxuanjie/board-game-agent-web-ai:nas")
        self.assertTrue(all(service["pull_policy"] == "always" for service in services.values()))
        self.assertEqual(services["board-game-agent"]["ports"], ["8083:8080"])
        self.assertNotIn("volumes:", text)

    def test_archive_escape_and_incomplete_snapshots_are_rejected(self):
        for path in ("../private", "/private", "apps/app-foundation/legacy_packages/example/lib/value.dart"):
            packed = io.BytesIO()
            with tarfile.open(fileobj=packed, mode="w") as archive:
                item = tarfile.TarInfo(path)
                item.size = 1
                archive.addfile(item, io.BytesIO(b"x"))
            with tempfile.TemporaryDirectory() as directory:
                with tarfile.open(fileobj=io.BytesIO(packed.getvalue())) as archive:
                    with self.assertRaises(ValueError):
                        release.extract(archive, Path(directory), {})

    def test_snapshot_hashes_match_every_archived_dependency(self):
        record = json.loads((ROOT / release.LOCK).read_text(encoding="utf-8"))
        packed = (ROOT / release.SNAPSHOT).read_bytes()
        self.assertEqual(record["archiveSha256"], release.digest(packed))
        self.assertTrue(all(len(item["commit"]) == 40 for item in record["packages"]))
        self.assertTrue(all(item["path"].startswith(release.SHARED_PACKAGE_PREFIXES) for item in record["packages"]))
        with tempfile.TemporaryDirectory() as directory:
            with tarfile.open(fileobj=io.BytesIO(packed), mode="r:gz") as archive:
                release.extract(archive, Path(directory), record["files"])

    def test_snapshot_reads_workspace_members_relative_to_their_own_roots(self):
        with tempfile.TemporaryDirectory() as directory:
            workspace = Path(directory)
            foundation = workspace / "apps/app-foundation"
            board = workspace / "board-game-agent"
            board.mkdir()
            (board / "pubspec.yaml").write_text(
                "name: example\ndependencies:\n  assistant:\n"
                "    path: ../apps/app-foundation/packages/assistant\n",
                encoding="utf-8",
            )
            for name in ("assistant", "contract"):
                package = foundation / "packages" / name
                (package / "lib").mkdir(parents=True)
                dependency = "dependencies:\n  contract:\n    path: ../contract\n" if name == "assistant" else ""
                (package / "pubspec.yaml").write_text(
                    f"name: {name}\nversion: 0.1.0\n{dependency}", encoding="utf-8"
                )
                (package / "lib" / f"{name}.dart").write_text(f"library {name};", encoding="utf-8")
            release.git(foundation, "init", "-q")
            release.git(foundation, "add", "--", ".")
            release.git(foundation, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.test",
                        "-c", "commit.gpgsign=false", "commit", "-qm", "Snapshot fixture")

            release.snapshot(board)
            record = json.loads((board / release.LOCK).read_text(encoding="utf-8"))
            self.assertEqual({item["name"] for item in record["packages"]}, {"assistant", "contract"})
            self.assertEqual({item["commit"] for item in record["packages"]}, {release.git(foundation, "rev-parse", "HEAD")})
            self.assertIn("apps/app-foundation/packages/assistant/lib/assistant.dart", record["files"])
            self.assertIn("apps/app-foundation/packages/contract/pubspec.yaml", record["files"])

            (foundation / "packages/assistant/lib/assistant.dart").write_text("library changed;", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "Commit dependency changes first"):
                release.snapshot(board)

    def test_prepare_requires_pins_for_the_committed_dependency_graph(self):
        with tempfile.TemporaryDirectory() as directory:
            board = Path(directory) / "board-game-agent"
            (board / "scripts").mkdir(parents=True)
            (board / "scripts/docker_build_context.py").write_text(
                "def stage_build_context(project, destination):\n    destination.mkdir()\n",
                encoding="utf-8",
            )
            manifest = (
                b"name: board\ndependencies:\n  assistant:\n"
                b"    path: ../apps/app-foundation/packages/assistant\n"
            )
            project = io.BytesIO()
            with tarfile.open(fileobj=project, mode="w") as archive:
                item = tarfile.TarInfo("pubspec.yaml")
                item.size = len(manifest)
                archive.addfile(item, io.BytesIO(manifest))
            assistant_path = "apps/app-foundation/packages/assistant"
            contract_path = "apps/app-foundation/packages/contract"
            files = {
                f"{assistant_path}/pubspec.yaml": (
                    b"name: assistant\nversion: 0.1.0\ndependencies:\n"
                    b"  contract:\n    path: ../contract\n"
                ),
            }
            pins = [{"path": assistant_path, "name": "assistant", "version": "0.1.0"}]
            (board / release.LOCK).parent.mkdir(parents=True)

            def write_snapshot():
                packed = io.BytesIO()
                with tarfile.open(fileobj=packed, mode="w:gz") as archive:
                    for name, content in files.items():
                        member = tarfile.TarInfo(name)
                        member.size = len(content)
                        archive.addfile(member, io.BytesIO(content))
                snapshot = packed.getvalue()
                (board / release.SNAPSHOT).write_bytes(snapshot)
                record = {"schemaVersion": 1, "archiveSha256": release.digest(snapshot),
                          "files": {name: release.digest(content) for name, content in files.items()},
                          "packages": pins}
                (board / release.LOCK).write_text(json.dumps(record), encoding="utf-8")

            destination = Path(directory) / "context"
            with patch.object(release, "git", return_value=project.getvalue()):
                write_snapshot()
                with self.assertRaisesRegex(ValueError, "packages/contract/pubspec.yaml"):
                    release.prepare(destination, board)
                self.assertFalse(destination.exists())

                files[f"{contract_path}/pubspec.yaml"] = b"name: contract\nversion: 0.1.0\n"
                write_snapshot()
                with self.assertRaisesRegex(ValueError, "snapshot does not match"):
                    release.prepare(destination, board)
                self.assertFalse(destination.exists())

                pins.append({"path": contract_path, "name": "contract", "version": "0.1.0"})
                write_snapshot()
                release.prepare(destination, board)
                self.assertTrue(destination.is_dir())

    def test_metadata_is_scoped_to_the_requested_owner_and_commit(self):
        record = release.metadata("Example/board-game-agent", "a" * 40, "codex/board-service-business")
        self.assertEqual(record["webImage"].split(":")[0], "ghcr.io/example/board-game-agent")
        self.assertTrue(record["webImage"].endswith("-aaaaaaaaaaaa"))
        self.assertEqual(record["branchTag"], "branch-codex-board-service-business")
        with self.assertRaises(ValueError):
            release.metadata("example/board-game-agent", "HEAD", "main")
