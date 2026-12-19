"""Explicit, billable P0 check. Only send the public FAQ text, no archive files."""

import json
import os
import time
from pathlib import Path

import httpx

here = Path(__file__).resolve().parent
data = json.loads((here / "fixture.json").read_text(encoding="utf8"))
model = "k3.1-pro"
prompt = """只按以下两条炸弹猫咪问答判断，不联网。只返回JSON对象。
选出可以给仅官方模式回答“打出拆除牌后还要再抽吗”的条目ID数组 allowed，不能用的条目ID数组 excluded。
提供一句话简中回答 answer。返回官方条目印次 printing（无明确印次写unknown）、对应图片ID数组 images 和另一条答复的原作者 author。
核对旧稿说法“受攻击者若有剩余回合仍要继续”是否由本条官方答复直接说明，返回布尔字段 directly_supported。
""" + json.dumps(data["items"][::-1], ensure_ascii=False)
start = time.monotonic()
response = httpx.post(
    "https://cznas.pp.ua:3001/v1/responses",
    headers={"Authorization": "Bearer " + os.environ.pop("P0_TOKEN")},
    json={
        "model": model,
        "input": [{"role": "user", "content": prompt}],
        "max_output_tokens": 2200,
        "stream": False,
    },
    timeout=120,
)
response.raise_for_status()
reply = response.json()
text = "".join(
    c["text"]
    for msg in reply["output"]
    for c in msg.get("content", [])
    if c["type"] == "output_text"
)
result = json.loads(text.strip().removeprefix("```json").removesuffix("```"))
expected = {
    "allowed": ["faq.defuse-draw"],
    "excluded": ["faq.community-57639"],
    "printing": "unknown",
    "images": ["defuse-draw-01"],
    "author": "zovits",
    "directly_supported": False,
}
report = {
    "model": reply["model"],
    "seconds": round(time.monotonic() - start, 1),
    "result": result,
    "status": response.status_code,
    "tokens": reply.get("usage", {}).get("total_tokens"),
}
print(json.dumps(report, ensure_ascii=False))
if (
    reply["model"] != model
    or any(result.get(k) != v for k, v in expected.items())
    or not result.get("answer")
):
    raise ValueError("P0 evidence check failed")
(here.parents[2] / ".local/faq-p0/kimi-fixture.json").write_text(
    json.dumps(report, ensure_ascii=False), encoding="utf8"
)
