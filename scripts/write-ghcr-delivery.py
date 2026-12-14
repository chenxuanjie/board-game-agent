"""Record verified images and generate Compose for published registry digests."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
from urllib.parse import urlsplit

import yaml

from ghcr_web_release import LOCK, ROOT, ai_input_digest, compose, git, nas_compose


def published(image, *, relay=False, reused=False, build_only=False, digest_override=None):
    info = json.loads(subprocess.check_output(["docker", "image", "inspect", image], text=True))[0]
    repository = image.rsplit(":", 1)[0]
    if digest_override:
        if not re.fullmatch(r"sha256:[a-f0-9]{64}", digest_override):
            raise ValueError("Invalid registry digest override")
        reference = f"{repository}@{digest_override}"
    else:
        reference = next((ref for ref in info.get("RepoDigests", []) if ref.startswith(repository + "@sha256:")), None)
    if not build_only and reference is None:
        raise ValueError("Pushed image has no matching registry digest")
    if info["Os"] != "linux" or info["Architecture"] != "amd64":
        raise ValueError("Unexpected image platform")
    labels = info["Config"].get("Labels") or {}
    source = labels.get("org.opencontainers.image.revision", "")
    if relay and (labels.get("io.board-game-agent.build-inputs") != ai_input_digest()
                  or re.fullmatch(r"[a-f0-9]{40}", source) is None):
        raise ValueError("Relay image does not match its declared source inputs")
    if not reused and source != git(ROOT, "rev-parse", "HEAD"):
        raise ValueError("Image source differs from the checked-out commit")
    return {
        "tag": image,
        "imageId": info["Id"],
        "sourceRevision": source,
        **({} if build_only else {"reference": reference}),
        **({"inputDigest": ai_input_digest(), "reused": reused} if relay else {}),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--web-image", required=True)
    parser.add_argument("--ai-image", required=True)
    parser.add_argument("--web-digest", default="")
    parser.add_argument("--ai-digest", default="")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--reuse-ai", action="store_true")
    parser.add_argument("--mode", choices=("publish-nas", "build"), default="publish-nas")
    args = parser.parse_args()
    if git(ROOT, "status", "--porcelain"):
        raise ValueError("Sources changed during image construction")
    build_only = args.mode == "build"
    nas_channel = args.mode == "publish-nas"
    web = published(args.web_image, build_only=build_only, digest_override=args.web_digest or None)
    ai = published(args.ai_image, relay=True, reused=args.reuse_ai, build_only=build_only, digest_override=args.ai_digest or None)
    args.output.mkdir(parents=True, exist_ok=True)
    if not build_only:
        configuration = args.output / "docker-compose.yml"
        configuration.write_text(compose(web["reference"], ai["reference"]), encoding="utf-8")
        subprocess.run(["docker", "compose", "-f", str(configuration), "config", "--quiet"], check=True)
    if nas_channel:
        reusable = args.output / "docker-compose.nas.yml"
        reusable.write_text(nas_compose(), encoding="utf-8")
        subprocess.run(["docker", "compose", "-f", str(reusable), "config", "--quiet"], check=True)
    dependencies = json.loads((ROOT / LOCK).read_text(encoding="utf-8"))
    services = yaml.safe_load(nas_compose())["services"]
    http_port = int(services["board-game-agent"]["ports"][0].rsplit(":", 2)[-2])
    browser_origin = services["web-ai"]["environment"]["WEB_PUBLIC_ORIGIN"]
    app_version = json.loads(
        subprocess.check_output(["docker", "image", "inspect", args.web_image], text=True)
    )[0]["Config"]["Labels"]["org.opencontainers.image.version"]
    record = {
        "schemaVersion": 1,
        "sourceRevision": git(ROOT, "rev-parse", "HEAD"),
        "dirtySource": False,
        "platform": "linux/amd64",
        "images": {"web": web, "webAi": ai},
        "dependencies": dependencies["packages"],
        "published": not build_only,
        "nasChannelPublished": nas_channel,
        "realNasDeployed": False,
        "httpPort": http_port,
        "httpsPort": urlsplit(browser_origin).port or 443,
        "browserOrigin": browser_origin,
        "apiRequiresBrowserOriginConfiguration": True,
        "applicationVersion": app_version,
    }
    batch_path = ROOT / "release-batch.json"
    if batch_path.is_file():
        batch = json.loads(batch_path.read_text(encoding="utf-8"))
        if f"{batch.get('versionName')}+{batch.get('buildNumber')}" == app_version and batch.get("batchId"):
            record["batchId"] = batch["batchId"]
    (args.output / "release.json").write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
    checksums = "".join(
        hashlib.sha256(path.read_bytes()).hexdigest() + "  " + path.name + "\n"
        for path in sorted(args.output.iterdir())
        if path.is_file() and path.name != "checksums.sha256"
    )
    (args.output / "checksums.sha256").write_text(checksums, encoding="utf-8")
    print(json.dumps(record, indent=2))


if __name__ == "__main__":
    main()
