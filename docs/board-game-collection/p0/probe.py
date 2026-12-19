"""P0 only. Offline contract probe, not a publishing compiler."""

import copy
import hashlib
import json
from pathlib import Path
from typing import Annotated, Literal
from urllib.parse import urlsplit

import yaml
from markdown_it import MarkdownIt
from PIL import Image
from pydantic import BaseModel, ConfigDict, Field

here = Path(__file__).resolve().parent
out = here.parents[2] / ".local/faq-p0"
game = "exploding-kittens"
key = "defuse-draw-01"
Text = Annotated[str, Field(min_length=1, pattern=r"\S")]
Id = Annotated[str, Field(pattern="^[a-z0-9][a-z0-9.-]*$")]
Authority = Literal["official", "designer_ruling", "community"]
Role = Literal["support", "designer", "publisher", "community"]


class Record(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)


class Source(Record):
    source_id: Id
    title: Text
    authority: Authority
    author_role: Role
    permalink: Text
    retrieved_at: Text
    author: Text | None = None
    post_id: Text | None = None
    posted_at: Text | None = None
    question_url: Text | None = None


class Picture(Record):
    id: Id
    resource_id: Text
    width: int = Field(gt=0)
    height: int = Field(gt=0)
    alt: Text
    file_sha256: str = Field(pattern="^[0-9a-f]{64}$")


class Item(Record):
    id: Id
    order: int = Field(gt=0)
    question: Text
    body_markdown: Text
    authority: Authority
    author_role: Role
    content_origin: Literal["original", "local_translation", "local_summary"]
    content_processing: Literal["faithful", "ai_edited", "ai_summary", "ai_synthesis"]
    disputed: bool
    ruleset_ids: list[Text] = Field(min_length=1)
    ruleset_labels: list[Text] = Field(min_length=1)
    sources: list[Source] = Field(min_length=1)
    images: list[Picture]


class Document(Record):
    schema_version: Literal[2]
    game_id: Id
    game_slug: Text
    game_title: Text
    language: Literal["zh-Hans"]
    item_count: int = Field(gt=0)
    items: list[Item] = Field(min_length=1)


def require(ok, code):
    if not ok:
        raise ValueError(code)


def validate(data, picture):
    doc = Document.model_validate(data)
    require(doc.game_id == game and doc.game_slug == "exploding_kittens", "edition")
    require(len({i.id for i in doc.items}) == len(doc.items) == doc.item_count, "count")
    for item in doc.items:
        source = item.sources[0]
        require(
            item.authority == source.authority
            and item.author_role == source.author_role,
            "identity",
        )
        require(
            item.ruleset_ids == ["unknown"] and item.ruleset_labels == ["未标印次"],
            "scope",
        )
        require(urlsplit(source.permalink).scheme == "https", "url")
        if source.authority == "community":
            require(
                source.author == "zovits"
                and source.post_id == "57639"
                and source.author_role == "community"
                and source.question_url
                and source.permalink == "https://boardgames.stackexchange.com/a/57639",
                "post",
            )
        tokens = MarkdownIt("commonmark").parse(item.body_markdown)
        ids = []
        for token in tokens:
            children = token.children or []
            for t in [token, *children]:
                require(
                    t.type not in {"link_open", "html_inline", "html_block"}, "link"
                )
                if t.type == "text":
                    require("://" not in t.content, "link")
                if t.type == "image":
                    require(
                        len(children) == 1
                        and t.attrGet("src") == "faq-image:" + key
                        and t.content == picture["alt"],
                        "image",
                    )
                    ids.append(key)
        require(
            [i.model_dump() for i in item.images] == ([picture] if ids else []), "media"
        )
    return doc


def compile_example(picture):
    items = []
    for block in (here / "sample.md").read_text(encoding="utf8").split("\n## ")[1:]:
        head, body = block.split("\n", 1)
        meta = dict(
            x.split(": ", 1)
            for x in head.split("<!-- ")[1].removesuffix(" -->").split(" | ")
        )
        require(meta["reader"] == "true" and meta["disputed"] == "false", "selection")
        question, answer = body.strip().split("**答**：")
        answer, fence = answer.split("```evidence")
        ref = yaml.safe_load(fence.split("```")[0])[0]
        ref.pop("kind")
        has_image = any(
            child.type == "image"
            for token in MarkdownIt("commonmark").parse(answer)
            for child in (token.children or [])
        )
        items.append(
            {
                "id": meta["id"],
                "order": len(items) + 1,
                "question": question.removeprefix("**问**：").strip(),
                "body_markdown": answer.strip(),
                "authority": ref["authority"],
                "author_role": ref["author_role"],
                "content_origin": "local_translation"
                if meta["processing"] == "faithful"
                else "local_summary",
                "content_processing": meta["processing"],
                "disputed": False,
                "ruleset_ids": ["unknown"],
                "ruleset_labels": ["未标印次"],
                "sources": [ref],
                "images": [picture] if has_image else [],
            }
        )
    return {
        "schema_version": 2,
        "game_id": game,
        "game_slug": "exploding_kittens",
        "game_title": "炸弹猫咪",
        "language": "zh-Hans",
        "item_count": len(items),
        "items": items,
    }


def dump(path, data):
    path.write_text(
        json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf8"
    )


def main():
    path = out / "defuse.png"
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    require(
        digest == "7f99a70d628f11fe707c9c7c11af5e906a3c59c0a1f9ba5807f0c0071bc4ff91",
        "bytes",
    )
    with Image.open(path) as image:
        width, height = image.size
        image.verify()
    pic = {
        "id": key,
        "resource_id": game + ":media:" + key,
        "width": width,
        "height": height,
        "file_sha256": digest,
        "alt": "拆除牌规则说明",
    }
    data = compile_example(pic)
    validate(data, pic)
    cases = json.loads((here / "cases.json").read_text(encoding="utf8"))
    for pointer, value, expected in cases:
        candidate = copy.deepcopy(data)
        parent = candidate
        *parts, last = pointer.split("/")
        for part in parts:
            parent = parent[int(part) if part.isdigit() else part]
        parent[last] = value
        try:
            validate(candidate, pic)
            result = "ok"
        except ValueError as error:
            result = "schema" if hasattr(error, "errors") else str(error)
        require(result == expected, f"{pointer}: {result} != {expected}")
    access = json.loads((here / "access.json").read_text(encoding="utf8"))
    for row in access:
        # Synthetic reader fixtures only. Unknown printing never becomes edition proof.
        result = "excluded"
        if row["read"]:
            result = "reader_only"
            if (
                row["ai"]
                and row["processing"] == "faithful"
                and (not row["only_official"] or row["authority"] == "official")
            ):
                result = "reference"
        require(result == row["expected"], row["case"])
    print(f"PASS {len(access)} synthetic access vectors")
    dump(here / "faq.schema.json", Document.model_json_schema())
    dump(here / "fixture.json", data)
    print(f"PASS {len(cases)} cases + baseline, {width}x{height}, {digest}")


if __name__ == "__main__":
    main()
