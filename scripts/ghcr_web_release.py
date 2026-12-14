"""Committed dependency snapshots, GHCR metadata and self-contained Web Compose."""
import argparse
import base64
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import tarfile
import time
import urllib.error
import urllib.request

import yaml

from ghcr_compose import render as render_compose

ROOT = Path(__file__).resolve().parents[1]
SNAPSHOT = Path("packaging/ci/shared-packages.tar.gz")
LOCK = Path("packaging/ci/shared-packages.lock.json")
SHARED_PACKAGE_PREFIXES = (
    "apps/app-foundation/legacy_packages/",
    "apps/app-foundation/packages/",
)
AI_INPUTS = (
    "packaging/docker/Dockerfile.ai",
    "packaging/docker/ai-requirements.lock",
    "services/web_account/requirements.txt",
    "services/web_account/ai_app.py",
    "services/web_account/ai_proxy.py",
)
MANIFEST_ACCEPT = ",".join((
    "application/vnd.oci.image.manifest.v1+json",
    "application/vnd.docker.distribution.manifest.v2+json",
    "application/vnd.oci.image.index.v1+json",
    "application/vnd.docker.distribution.manifest.list.v2+json",
))


def ai_input_digest(root=ROOT):
    locked = (root / "packaging/docker/ai-requirements.lock").read_text(encoding="utf-8")
    for requirement in (root / "services/web_account/requirements.txt").read_text(encoding="utf-8-sig").splitlines():
        if requirement.strip() and not requirement.startswith("#") and not any(
                line.split(" ", 1)[0] == requirement.strip() for line in locked.splitlines()):
            raise ValueError("Update the relay dependency lock before publishing")
    value = hashlib.sha256(b"linux/amd64\0")
    for name in AI_INPUTS:
        value.update(name.encode() + b"\0")
        value.update((root / name).read_bytes().replace(b"\r\n", b"\n") + b"\0")
    return value.hexdigest()


def _ghcr_token(repository, *, username="", token=""):
    headers = {}
    if token:
        actor = username or "x-access-token"
        encoded = base64.b64encode(f"{actor}:{token}".encode("utf-8")).decode("ascii")
        headers["Authorization"] = "Basic " + encoded
    request = urllib.request.Request(
        "https://ghcr.io/token?service=ghcr.io&scope=repository:" + repository + ":pull",
        headers=headers,
    )
    with urllib.request.urlopen(request, timeout=15) as response:
        return json.load(response)["token"]


def _ghcr_json(url, bearer, *, accept=None):
    headers = {"Authorization": "Bearer " + bearer}
    if accept:
        headers["Accept"] = accept
    request = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(request, timeout=15) as response:
        return json.load(response)


def ai_channel_matches(image, expected_digest, *, username="", token=""):
    """Check whether the published GHCR relay tag already matches expected_digest."""
    match = re.fullmatch(r"ghcr\.io/([a-z0-9_./-]+):([a-zA-Z0-9_.-]+)", image)
    if not match:
        raise ValueError("Expected a fixed GHCR image tag")
    if not re.fullmatch(r"[a-f0-9]{64}", expected_digest):
        raise ValueError("Expected a 64-char SHA-256 input digest")
    repository, tag = match.groups()
    for attempt in range(3):
        try:
            bearer = _ghcr_token(repository, username=username, token=token)
            manifest = _ghcr_json(
                f"https://ghcr.io/v2/{repository}/manifests/{tag}",
                bearer,
                accept=MANIFEST_ACCEPT,
            )
            if "manifests" in manifest:
                selected = next(
                    (
                        item["digest"]
                        for item in manifest["manifests"]
                        if (item.get("platform") or {}).get("os") == "linux"
                        and (item.get("platform") or {}).get("architecture") == "amd64"
                    ),
                    None,
                )
                if not selected:
                    return False
                manifest = _ghcr_json(
                    f"https://ghcr.io/v2/{repository}/manifests/{selected}",
                    bearer,
                    accept=MANIFEST_ACCEPT,
                )
            config_digest = (manifest.get("config") or {}).get("digest", "")
            if not re.fullmatch(r"sha256:[a-f0-9]{64}", config_digest):
                return False
            config_blob = _ghcr_json(
                f"https://ghcr.io/v2/{repository}/blobs/{config_digest}",
                bearer,
            )
            labels = (config_blob.get("config") or {}).get("Labels") or {}
            return labels.get("io.board-game-agent.build-inputs") == expected_digest
        except urllib.error.HTTPError as error:
            if error.code == 404:
                return False
            if error.code < 500 or attempt == 2:
                raise RuntimeError(f"Cannot check GHCR relay access (HTTP {error.code})") from None
        except (urllib.error.URLError, TimeoutError):
            if attempt == 2:
                raise RuntimeError("Cannot check GHCR relay connectivity") from None
        time.sleep(attempt + 1)
    return False


def git(folder, *args, binary=False):
    result = subprocess.run(["git", "-C", str(folder), *args], check=True, capture_output=True)
    return result.stdout if binary else result.stdout.decode().strip()


def digest(data):
    return hashlib.sha256(data).hexdigest()


def dependencies(root, *, from_snapshot=False):
    seen = set()
    pending = [root]
    while pending:
        folder = pending.pop().resolve()
        if folder in seen:
            continue
        if not folder.is_relative_to(root.parent):
            raise ValueError("Path dependency escaped the workspace")
        seen.add(folder)
        manifest = folder / "pubspec.yaml"
        if from_snapshot and not manifest.is_file():
            path = folder.relative_to(root.parent).as_posix()
            raise ValueError(
                f"Missing {path}/pubspec.yaml in the Web build inputs. "
                "Commit the dependency and regenerate the shared-package snapshot."
            )
        document = yaml.safe_load(manifest.read_text(encoding="utf-8-sig"))
        for section in ("dependencies", "dev_dependencies", "dependency_overrides"):
            for value in (document.get(section) or {}).values():
                if isinstance(value, dict) and "path" in value:
                    pending.append(folder / value["path"])
        if not folder.is_relative_to(root):
            yield folder, document


def snapshot(root=ROOT):
    packages = []
    files = {}
    for folder, document in sorted(dependencies(root), key=lambda item: str(item[0])):
        prefix = folder.relative_to(root.parent).as_posix()
        if not prefix.startswith(SHARED_PACKAGE_PREFIXES):
            raise ValueError("External dependency must be under app-foundation packages or legacy_packages")
        if git(folder, "status", "--porcelain", "--untracked-files=all", "--", "."):
            raise ValueError(f"Commit dependency changes first: {document['name']}")
        commit = git(folder, "rev-parse", "HEAD")
        packages.append({"name": document["name"], "version": document.get("version"),
                         "commit": commit, "path": prefix})
        names = git(folder, "ls-files", "-z", "--", ".").split("\0")
        for name in names:
            if not name or not (
                name.startswith(("lib/", "assets/", "bin/", "android/", "windows/", "ios/", "linux/", "macos/", "web/"))
                or name in {"pubspec.yaml", "pubspec.lock", "LICENSE", "NOTICE"}
            ):
                continue
            path = folder / name
            if path.is_symlink() or not path.is_file() or path.stat().st_size > 16 * 1024**2:
                raise ValueError("Unsafe dependency source file")
            if any(part.startswith(".") for part in Path(name).parts):
                raise ValueError("Hidden dependency files cannot enter CI snapshots")
            files[f"{prefix}/{name}"] = path.read_bytes()
    if not packages:
        raise ValueError("No external dependencies found")
    output = io.BytesIO()
    with gzip.GzipFile(fileobj=output, mode="wb", filename="", mtime=0) as compressed:
        with tarfile.open(fileobj=compressed, mode="w") as archive:
            for name, content in sorted(files.items()):
                item = tarfile.TarInfo(name)
                item.size, item.mode, item.mtime = len(content), 0o644, 0
                archive.addfile(item, io.BytesIO(content))
    packed = output.getvalue()
    (root / SNAPSHOT).parent.mkdir(parents=True, exist_ok=True)
    (root / SNAPSHOT).write_bytes(packed)
    record = {"schemaVersion": 1, "archiveSha256": digest(packed), "packages": packages,
              "files": {name: digest(content) for name, content in sorted(files.items())}}
    (root / LOCK).write_text(json.dumps(record, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Snapshotted {len(packages)} committed packages; {len(packed)} bytes; no private profiles")


def extract(archive, destination, expected=None):
    found = {}
    for item in archive:
        path = Path(item.name)
        if path.is_absolute() or ".." in path.parts or not (item.isdir() or item.isfile()):
            raise ValueError("Unsafe archive entry")
        if item.isdir():
            continue
        content = archive.extractfile(item).read()
        if expected is not None and expected.get(item.name) != digest(content):
            raise ValueError("Dependency file digest mismatch")
        if item.name in found:
            raise ValueError("Duplicate archive entry")
        found[item.name] = digest(content)
        target = destination / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content)
    if expected is not None and found != expected:
        raise ValueError("Dependency snapshot is incomplete")


def restore(root=ROOT):
    """Restore committed shared-package snapshot beside an isolated app checkout."""
    workspace = root.resolve().parent
    if (workspace / "apps/app-foundation").exists():
        raise ValueError("Restore the snapshot beside an isolated CI checkout without local app-foundation")
    record = json.loads((root / LOCK).read_text(encoding="utf-8"))
    packed = (root / SNAPSHOT).read_bytes()
    if record["schemaVersion"] != 1 or digest(packed) != record["archiveSha256"]:
        raise ValueError("Dependency archive digest mismatch")
    with tarfile.open(fileobj=io.BytesIO(packed), mode="r:gz") as archive:
        extract(archive, workspace, record["files"])
    required = {
        folder.relative_to(workspace).as_posix(): (document["name"], document.get("version"))
        for folder, document in dependencies(root.resolve(), from_snapshot=True)
    }
    pinned = {item["path"]: (item["name"], item["version"]) for item in record["packages"]}
    if required != pinned or len(pinned) != len(record["packages"]):
        raise ValueError(
            "The shared-package snapshot does not match the application's path dependencies. "
            "Regenerate the snapshot before building."
        )
    print(f"Restored {len(pinned)} pinned shared packages beside {root.name}")


def metadata(repository, commit, root=ROOT):
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repository):
        raise ValueError("Expected GitHub owner/repository")
    if not re.fullmatch(r"[a-f0-9]{40}", commit):
        raise ValueError("Expected a complete source commit")
    version = str(yaml.safe_load((root / "pubspec.yaml").read_text(encoding="utf-8-sig"))["version"])
    if not re.fullmatch(r"\d+\.\d+\.\d+\+\d+", version):
        raise ValueError("Expected an application version with a build number")
    owner = repository.split("/")[0].lower()
    web_repo = f"ghcr.io/{repository.lower()}"
    ai_repo = f"ghcr.io/{owner}/board-game-agent-web-ai"
    ai_digest = ai_input_digest(root)
    return {
        "applicationVersion": version,
        "sourceRevision": commit,
        "webRepository": web_repo,
        "aiRepository": ai_repo,
        "webBuildImage": f"{web_repo}:build-{commit}",
        "aiBuildImage": f"{ai_repo}:build-{commit}",
        "webChannelImage": f"{web_repo}:nas",
        "aiChannelImage": f"{ai_repo}:nas",
        "aiInputDigest": ai_digest,
    }


def compose(web_image, ai_image):
    return render_compose(nas_compose(), {"board-game-agent": web_image, "web-ai": ai_image})


def nas_compose():
    return (ROOT / "packaging/docker/docker-compose.ghcr.yml").read_text(encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("snapshot")
    commands.add_parser("restore")
    meta_parser = commands.add_parser("metadata")
    meta_parser.add_argument("--repository", required=True)
    meta_parser.add_argument("--commit", required=True)
    meta_parser.add_argument("--github-output", type=Path)
    relay_parser = commands.add_parser("resolve-ai")
    relay_parser.add_argument("--image", required=True)
    relay_parser.add_argument("--expected-digest", required=True)
    relay_parser.add_argument("--github-output", type=Path, required=True)
    compose_parser = commands.add_parser("compose")
    compose_parser.add_argument("--web-image", required=True)
    compose_parser.add_argument("--ai-image", required=True)
    compose_parser.add_argument("--output", type=Path, required=True)
    nas_parser = commands.add_parser("nas-compose")
    nas_parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.command == "snapshot":
        snapshot()
    elif args.command == "restore":
        restore()
    elif args.command == "metadata":
        record = metadata(args.repository, args.commit)
        print(json.dumps(record, indent=2))
        if args.github_output:
            with args.github_output.open("a", encoding="utf-8") as output:
                for key, value in record.items():
                    output.write(f"{key}={value}\n")
    elif args.command == "resolve-ai":
        token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GHCR_TOKEN") or ""
        actor = os.environ.get("GITHUB_ACTOR") or ""
        matches = ai_channel_matches(args.image, args.expected_digest, username=actor, token=token)
        with args.github_output.open("a", encoding="utf-8") as output:
            output.write("build=" + ("false" if matches else "true") + "\n")
        print("Reuse the published relay channel image" if matches else "Relay inputs changed or missing; build once")
    elif args.command == "nas-compose":
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(nas_compose(), encoding="utf-8")
    else:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(compose(args.web_image, args.ai_image), encoding="utf-8")


if __name__ == "__main__":
    main()
