"""Publish verified images to the two existing :nas tags with guarded rollback."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

DIGEST = r"sha256:[0-9a-f]{64}"


def docker(*args):
    return subprocess.run(["docker", *args], check=True, text=True, capture_output=True,
                          timeout=1200 if args[0] == "push" else 120).stdout.strip()


def inspect(tag):
    try:
        value = docker("buildx", "imagetools", "inspect", "--format", "{{.Manifest.Digest}}", tag)
    except subprocess.CalledProcessError as exc:
        if "manifest unknown" in exc.stderr.lower() or f"{tag}: not found" in exc.stderr:
            return None
        raise
    if not re.fullmatch(DIGEST, value):
        raise ValueError(f"Invalid digest for {tag}")
    return value


def push(source, tag):
    docker("tag", source, tag)
    output = docker("push", tag)
    match = re.search(r"digest:\s*(" + DIGEST + r")\b", output)
    if not match:
        raise RuntimeError(f"Missing push acknowledgement for {tag}")
    return match[1]


def publish(channels, journal, record):
    state = {tag: {"before": inspect(tag), "target": None} for tag in channels}

    def save(phase):
        tmp = journal.with_suffix(".tmp")
        tmp.write_text(json.dumps({"phase": phase, "channels": state}, indent=2), encoding="utf-8")
        tmp.replace(journal)

    def verify():
        for tag, entry in state.items():
            if inspect(tag) != entry["target"]:
                raise RuntimeError(f"Channel changed during publication: {tag}")

    save("prepared")
    try:
        # Check the reused relay before making any remote change.
        for tag, source in sorted(channels.items(), key=lambda item: item[1] is not None):
            entry = state[tag]
            if inspect(tag) != entry["before"]:
                raise RuntimeError(f"Concurrent channel change: {tag}")
            if source is None:
                refs = json.loads(docker("image", "inspect", "--format", "{{json .RepoDigests}}", tag))
                if not entry["before"] or tag.rsplit(":", 1)[0] + "@" + entry["before"] not in refs:
                    raise RuntimeError("Verified local relay differs from registry")
                entry["target"] = entry["before"]
            else:
                entry["attempted"] = True
                save("pushing")
                entry["target"] = push(source, tag)
                save("checking")
                if inspect(tag) != entry["target"]:
                    raise RuntimeError(f"Unverified push: {tag}")
        verify()
        record({tag: entry["target"] for tag, entry in state.items()})
        verify()
        save("published")
    except Exception:
        for tag, entry in reversed(state.items()):
            if not entry.get("attempted"):
                continue
            try:
                current = inspect(tag)
                before = entry["before"]
                if current != before and before and current and current == entry["target"]:
                    docker("buildx", "imagetools", "create", "--prefer-index=false",
                           "--tag", tag, tag.rsplit(":", 1)[0] + "@" + before)
                    current = inspect(tag)
                entry["observed"] = current
                entry["recovery"] = "restored" if current == before else "manual"
            except Exception:
                entry["recovery"] = "manual"
        save("failed")
        print(journal.read_text(encoding="utf-8"), file=sys.stderr)
        raise


def main():
    web, relay = os.environ["WEB_CHANNEL_IMAGE"], os.environ["AI_CHANNEL_IMAGE"]
    build = os.environ["BUILD_AI"] == "true"
    channels = {web: os.environ["WEB_BUILD_IMAGE"], relay: os.environ["AI_BUILD_IMAGE"] if build else None}
    out = Path("release/ghcr")
    generated = [out / name for name in ("release.json", "checksums.sha256",
                                          "docker-compose.yml", "docker-compose.nas.yml")]
    if any(path.exists() for path in generated):
        raise FileExistsError("Use a clean release directory for NAS publication")
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        stage = Path(tmp)
        shutil.copy2(out / "validation.json", stage)

        def record(digests):
            subprocess.run([sys.executable, "scripts/write-ghcr-delivery.py", "--mode", "publish-nas",
                            "--web-image", web, "--ai-image", relay, "--web-digest", digests[web],
                            "--ai-digest", digests[relay], "--output", tmp,
                            *([] if build else ["--reuse-ai"])], check=True, timeout=180)
            for path in generated:
                (stage / path.name).replace(path)

        try:
            publish(channels, out / "channel-state.json", record)
        except Exception:
            for path in generated:
                path.unlink(missing_ok=True)
            raise
    result = json.loads((out / "channel-state.json").read_text(encoding="utf-8"))
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as summary:
        for tag, entry in result["channels"].items():
            print(f"Published {tag} at {entry['target']}", file=summary)


if __name__ == "__main__":
    main()
