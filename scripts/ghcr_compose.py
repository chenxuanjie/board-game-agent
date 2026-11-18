"""Render immutable image references from a project-owned NAS Compose."""

import re

import yaml


REPOSITORY = r"ghcr\.io/[a-z0-9][a-z0-9._-]*(?:/[a-z0-9][a-z0-9._-]*)+"
TAG = r"[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}"
DIGEST = r"sha256:[a-f0-9]{64}"


def render(template, references):
    """Validate the channel configuration and replace only the image fields."""
    document = yaml.safe_load(template)
    if not isinstance(document, dict) or not isinstance(document.get("services"), dict):
        raise ValueError("Expected a Compose services mapping")
    services = document["services"]
    if not services or set(services) != set(references) or "${" in template or "include" in document:
        raise ValueError("Compose must declare its deployment services and resolve all variables")
    for name, service in services.items():
        if (
            not isinstance(service, dict)
            or service.keys() & {"build", "env_file", "extends"}
            or service.get("pull_policy") != "always"
            or re.fullmatch(rf"{REPOSITORY}:{TAG}", str(service.get("image", ""))) is None
        ):
            raise ValueError(f"Expected a pull-only GHCR channel service: {name}")
        repository = service["image"].rsplit(":", 1)[0]
        reference = references[name]
        if re.fullmatch(rf"{re.escape(repository)}@{DIGEST}", reference) is None:
            raise ValueError(f"Expected a digest from the configured repository: {name}")
        service["image"] = reference
    return yaml.safe_dump(document, sort_keys=False, allow_unicode=True)
