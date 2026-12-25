import base64
import importlib.util
import io
import json
from pathlib import Path
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch
import urllib.error

import yaml

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import publish_nas_channels as nas
spec = importlib.util.spec_from_file_location("ghcr_web", ROOT / "scripts/ghcr_web_release.py")
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)
delivery_spec = importlib.util.spec_from_file_location("write_delivery", ROOT / "scripts/write-ghcr-delivery.py")
delivery = importlib.util.module_from_spec(delivery_spec)
delivery_spec.loader.exec_module(delivery)


class ChannelPublicationTest(unittest.TestCase):
    web, relay = "ghcr.io/example/web:nas", "ghcr.io/example/relay:nas"
    old, new, other = ("sha256:" + char * 64 for char in "abc")

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.journal = Path(tmp.name) / "state.json"
        self.images = {self.web: "local-web", self.relay: "local-relay"}
        self.registry = dict.fromkeys(self.images, self.old)
        self.local = self.old
        self.fail = None
        mock = patch.object(nas, "docker", side_effect=self.docker)
        self.addCleanup(mock.stop)
        self.commands = mock.start()

    def docker(self, *args):
        tag = args[-1]
        if args[:3] == ("buildx", "imagetools", "inspect"):
            if tag not in self.registry:
                raise nas.subprocess.CalledProcessError(1, args, stderr="manifest unknown")
            return self.registry[tag]
        if args[:3] == ("buildx", "imagetools", "create"):
            self.registry[args[-2]] = args[-1].split("@")[1]
        elif args[0] == "push":
            if tag == self.fail:
                raise RuntimeError("push failed")
            self.registry[tag] = self.new
            return f"nas: digest: {self.new} size: 345"
        elif args[0] == "image":
            return json.dumps([tag.split(":")[0] + "@" + self.local])
        elif args[0] != "tag":
            raise AssertionError(args)

    def failed(self, record=lambda _: None):
        with patch("sys.stderr", io.StringIO()), self.assertRaises(RuntimeError):
            nas.publish(self.images, self.journal, record)
        data = json.loads(self.journal.read_text())
        self.assertEqual(data["phase"], "failed")
        return data["channels"]

    def test_second_push_failure_restores_web(self):
        self.fail = self.relay
        self.assertEqual(self.failed()[self.web]["recovery"], "restored")
        self.assertEqual(self.registry, dict.fromkeys(self.images, self.old))

    def test_record_failure_restores_both(self):
        def fail(_):
            raise RuntimeError("record failed")

        self.failed(fail)
        self.assertEqual(self.registry, dict.fromkeys(self.images, self.old))

    def test_concurrent_change_is_preserved(self):
        def overwrite(_):
            self.registry[self.web] = self.other

        self.assertEqual(self.failed(overwrite)[self.web]["recovery"], "manual")
        self.assertEqual(self.registry, {self.web: self.other, self.relay: self.old})

    def test_first_publication_without_previous_digest(self):
        del self.registry[self.web]
        self.fail = self.relay
        self.assertEqual(self.failed()[self.web]["recovery"], "manual")

    def test_reuse_checks_local_digest_before_push(self):
        self.images[self.relay] = None
        self.local = self.other
        self.failed()
        self.assertFalse(any(c.args[0] == "push" for c in self.commands.call_args_list))
        self.local = self.old
        records = []
        nas.publish(self.images, self.journal, records.append)
        self.assertEqual(records, [{self.web: self.new, self.relay: self.old}])
        self.assertEqual(json.loads(self.journal.read_text())["phase"], "published")


class GhcrWebTests(unittest.TestCase):
    def test_build_only_delivery_accepts_unpushed_images_and_has_no_deployment_compose(self):
        source = "a" * 40
        labels = {
            "org.opencontainers.image.revision": source,
            "org.opencontainers.image.version": "5.5.1+73",
            "io.board-game-agent.build-inputs": "b" * 64,
        }
        inspect = json.dumps([{"Id": "sha256:" + "c" * 64, "Os": "linux", "Architecture": "amd64",
                               "RepoDigests": [], "Config": {"Labels": labels}}])
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / delivery.LOCK).parent.mkdir(parents=True)
            (root / delivery.LOCK).write_text('{"packages": []}', encoding="utf-8")
            output = root / "output"
            output.mkdir()
            (output / "validation.json").write_text('{"passed": true}', encoding="utf-8")
            args = ["write-ghcr-delivery.py", "--output", str(output), "--mode", "build", "--web-image",
                    "ghcr.io/chenxuanjie/board-game-agent:build-" + source, "--ai-image",
                    "ghcr.io/chenxuanjie/board-game-agent-web-ai:build-" + source]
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

    def test_publish_nas_delivery_writes_pinned_and_channel_compose_without_batch_mismatch_block(self):
        source = "a" * 40
        ai_source = "f" * 40
        web_inspect = json.dumps([{"Id": "sha256:" + "c" * 64, "Os": "linux", "Architecture": "amd64",
                                   "RepoDigests": [],
                                   "Config": {"Labels": {"org.opencontainers.image.revision": source,
                                                         "org.opencontainers.image.version": "5.6.0+74"}}}])
        ai_inspect = json.dumps([{"Id": "sha256:" + "d" * 64, "Os": "linux", "Architecture": "amd64",
                                  "RepoDigests": [],
                                  "Config": {"Labels": {"org.opencontainers.image.revision": ai_source,
                                                        "io.board-game-agent.build-inputs": "b" * 64}}}])

        def fake_inspect(command, **kwargs):
            return ai_inspect if "web-ai" in command[-1] else web_inspect

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / delivery.LOCK).parent.mkdir(parents=True)
            (root / delivery.LOCK).write_text('{"packages": []}', encoding="utf-8")
            # A stale release-batch.json from an older batch must not block branch NAS publishing.
            (root / "release-batch.json").write_text(json.dumps({
                "schemaVersion": 1, "appId": "board_game_agent",
                "batchId": "00000000-0000-4000-8000-000000000001",
                "versionName": "5.5.1", "buildNumber": 73,
            }), encoding="utf-8")
            output = root / "output"
            output.mkdir()
            (output / "validation.json").write_text('{"passed": true}', encoding="utf-8")
            args = [
                "write-ghcr-delivery.py", "--output", str(output), "--mode", "publish-nas",
                "--web-image", "ghcr.io/chenxuanjie/board-game-agent:nas",
                "--ai-image", "ghcr.io/chenxuanjie/board-game-agent-web-ai:nas",
                "--web-digest", "sha256:" + "1" * 64,
                "--ai-digest", "sha256:" + "2" * 64,
                "--reuse-ai",
            ]
            with (patch.object(delivery, "ROOT", root), patch.object(sys, "argv", args),
                  patch.object(delivery, "git", side_effect=lambda _, operation, *rest: source if operation == "rev-parse" else ""),
                  patch.object(delivery, "ai_input_digest", return_value="b" * 64),
                  patch.object(delivery.subprocess, "check_output", side_effect=fake_inspect),
                  patch.object(delivery.subprocess, "run") as compose_command, patch("sys.stdout", io.StringIO())):
                delivery.main()
                self.assertEqual(compose_command.call_count, 2)
            record = json.loads((output / "release.json").read_text(encoding="utf-8"))
            self.assertTrue(record["published"])
            self.assertTrue(record["nasChannelPublished"])
            self.assertNotIn("batchId", record)
            self.assertEqual(record["images"]["web"]["reference"],
                             "ghcr.io/chenxuanjie/board-game-agent@sha256:" + "1" * 64)
            self.assertEqual(record["images"]["webAi"]["sourceRevision"], ai_source)
            self.assertTrue(record["images"]["webAi"]["reused"])
            self.assertEqual(
                {path.name for path in output.iterdir()},
                {"validation.json", "checksums.sha256", "release.json", "docker-compose.yml", "docker-compose.nas.yml"},
            )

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

    def test_ai_channel_matches_checks_label_with_auth_and_handles_404_and_403(self):
        image = "ghcr.io/example/board-game-agent-web-ai:nas"
        digest_val = "a" * 64
        seen_headers = []

        def fake_open(req, timeout=15):
            seen_headers.append((req.full_url, dict(req.header_items())))
            if "/token?" in req.full_url:
                return io.BytesIO(b'{"token":"bearer-tok"}')
            if "/manifests/nas" in req.full_url:
                return io.BytesIO(json.dumps({
                    "manifests": [{"platform": {"os": "linux", "architecture": "amd64"},
                                   "digest": "sha256:" + "1" * 64}]
                }).encode())
            if "/manifests/sha256:" in req.full_url:
                return io.BytesIO(json.dumps({"config": {"digest": "sha256:" + "2" * 64}}).encode())
            return io.BytesIO(json.dumps({"config": {"Labels": {
                "io.board-game-agent.build-inputs": digest_val,
            }}}).encode())

        with patch.object(release.urllib.request, "urlopen", side_effect=fake_open):
            self.assertTrue(release.ai_channel_matches(image, digest_val, username="alice", token="tok-123"))
            expected_basic = "Basic " + base64.b64encode(b"alice:tok-123").decode("ascii")
            self.assertEqual(seen_headers[0][1]["Authorization"], expected_basic)

        with patch.object(release.urllib.request, "urlopen", side_effect=fake_open):
            self.assertFalse(release.ai_channel_matches(image, "b" * 64))

        for status in (404, 403):
            failure = urllib.error.HTTPError("https://ghcr.io", status, "fixture", {}, None)
            with patch.object(release.urllib.request, "urlopen",
                              side_effect=[io.BytesIO(b'{"token":"fixture"}'), failure]):
                if status == 404:
                    self.assertFalse(release.ai_channel_matches(image, digest_val))
                else:
                    with self.assertRaisesRegex(RuntimeError, "403"):
                        release.ai_channel_matches(image, digest_val)

    def test_compose_has_new_ports_and_no_old_nas_data_dependencies(self):
        web = "ghcr.io/chenxuanjie/board-game-agent@sha256:" + "a" * 64
        relay = "ghcr.io/chenxuanjie/board-game-agent-web-ai@sha256:" + "b" * 64
        text = release.compose(web, relay)
        document = release.yaml.safe_load(text)
        services = document["services"]
        self.assertEqual(set(services), {"board-game-agent", "web-ai"})
        self.assertNotIn("ports", services["web-ai"])
        for service in services.values():
            self.assertEqual(service["stop_grace_period"], "60s")
        self.assertEqual(services["board-game-agent"]["stop_signal"], "SIGQUIT")
        self.assertEqual(services["web-ai"]["stop_signal"], "SIGTERM")
        self.assertEqual(services["web-ai"]["environment"]["UVICORN_TIMEOUT_GRACEFUL_SHUTDOWN"], "45")
        main = (ROOT / "packaging/docker/nginx-main.conf").read_text()
        self.assertIn("worker_shutdown_timeout 45s;", main)
        self.assertEqual(services["board-game-agent"]["environment"]["APP_SERVICE_UPSTREAM"],
                         "http://192.168.1.55:18280")
        nginx = (ROOT / "packaging/docker/nginx.conf").read_text()
        self.assertIn("http://web-ai:8000", nginx)
        self.assertIn("proxy_pass ${APP_SERVICE_UPSTREAM}/;", nginx)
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
        self.assertFalse((ROOT / "docker-compose.ghcr.yml").exists())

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
                if name == "assistant":
                    (package / "android/src").mkdir(parents=True)
                    (package / "android/src/Plugin.kt").write_text("class Plugin", encoding="utf-8")
                    (package / "windows").mkdir(parents=True)
                    (package / "windows/plugin.cpp").write_text("// win", encoding="utf-8")
            release.git(foundation, "init", "-q")
            release.git(foundation, "add", "--", ".")
            release.git(foundation, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.test",
                        "-c", "commit.gpgsign=false", "commit", "-qm", "Snapshot fixture")

            release.snapshot(board)
            record = json.loads((board / release.LOCK).read_text(encoding="utf-8"))
            self.assertEqual({item["name"] for item in record["packages"]}, {"assistant", "contract"})
            self.assertEqual({item["commit"] for item in record["packages"]}, {release.git(foundation, "rev-parse", "HEAD")})
            self.assertIn("apps/app-foundation/packages/assistant/lib/assistant.dart", record["files"])
            self.assertIn("apps/app-foundation/packages/assistant/android/src/Plugin.kt", record["files"])
            self.assertIn("apps/app-foundation/packages/assistant/windows/plugin.cpp", record["files"])
            self.assertIn("apps/app-foundation/packages/contract/pubspec.yaml", record["files"])

            (foundation / "packages/assistant/lib/assistant.dart").write_text("library changed;", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "Commit dependency changes first"):
                release.snapshot(board)

    def test_restore_extracts_beside_isolated_checkout_and_rejects_existing_foundation(self):
        with tempfile.TemporaryDirectory() as directory:
            workspace = Path(directory)
            board = workspace / "board-game-agent"
            board.mkdir()
            (board / "pubspec.yaml").write_text(
                "name: board\ndependencies:\n  assistant:\n"
                "    path: ../apps/app-foundation/packages/assistant\n",
                encoding="utf-8",
            )
            assistant_path = "apps/app-foundation/packages/assistant"
            contract_path = "apps/app-foundation/packages/contract"
            files = {
                f"{assistant_path}/pubspec.yaml": (
                    b"name: assistant\nversion: 0.1.0\ndependencies:\n"
                    b"  contract:\n    path: ../contract\n"
                ),
                f"{contract_path}/pubspec.yaml": b"name: contract\nversion: 0.1.0\n",
            }
            pins = [
                {"path": assistant_path, "name": "assistant", "version": "0.1.0", "commit": "a" * 40},
                {"path": contract_path, "name": "contract", "version": "0.1.0", "commit": "a" * 40},
            ]
            (board / release.LOCK).parent.mkdir(parents=True)
            packed = io.BytesIO()
            with tarfile.open(fileobj=packed, mode="w:gz") as archive:
                for name, content in files.items():
                    member = tarfile.TarInfo(name)
                    member.size = len(content)
                    archive.addfile(member, io.BytesIO(content))
            blob = packed.getvalue()
            (board / release.SNAPSHOT).write_bytes(blob)
            (board / release.LOCK).write_text(json.dumps({
                "schemaVersion": 1,
                "archiveSha256": release.digest(blob),
                "files": {name: release.digest(content) for name, content in files.items()},
                "packages": pins,
            }), encoding="utf-8")

            release.restore(board)
            self.assertTrue((workspace / contract_path / "pubspec.yaml").is_file())
            with self.assertRaisesRegex(ValueError, "isolated CI checkout"):
                release.restore(board)

    def test_metadata_is_scoped_to_the_requested_owner_and_commit(self):
        record = release.metadata("Example/board-game-agent", "a" * 40)
        self.assertEqual(record["webChannelImage"], "ghcr.io/example/board-game-agent:nas")
        self.assertEqual(record["aiChannelImage"], "ghcr.io/example/board-game-agent-web-ai:nas")
        self.assertEqual(record["webBuildImage"], "ghcr.io/example/board-game-agent:build-" + "a" * 40)
        self.assertNotIn("branchTag", record)
        with self.assertRaises(ValueError):
            release.metadata("example/board-game-agent", "HEAD")

    def test_workflow_triggers_any_branch_uses_two_modes_and_logs_in_before_resolve(self):
        text = (ROOT / ".github/workflows/web-ghcr.yml").read_text(encoding="utf-8")
        self.assertNotIn("RELEASE_PUBLISH_KEY", text)
        self.assertNotIn("branchTag", text)
        workflow = yaml.safe_load(text)
        triggers = workflow.get("on", workflow.get(True))
        self.assertEqual(triggers["push"]["branches"], ["**"])
        self.assertNotIn("pull_request", triggers)
        delivery_input = triggers["workflow_dispatch"]["inputs"]["delivery_mode"]
        self.assertEqual(delivery_input["options"], ["publish-nas", "build"])
        self.assertEqual(delivery_input["default"], "publish-nas")
        steps = workflow["jobs"]["images"]["steps"]
        names = [step.get("name", "") for step in steps]
        self.assertLess(names.index("Log in to GHCR"), names.index("Resolve unchanged BYOK relay image"))
