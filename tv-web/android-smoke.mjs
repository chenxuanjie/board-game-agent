import assert from "node:assert/strict";
import { chromium } from "playwright-core";
import { pathToFileURL } from "node:url";
import { resolve } from "node:path";

// Test the actual offline Gradle output with a stand-in for the WebView channel.
const entry = resolve(
  process.argv[2] || "../build/app/generated/boardTvAssets/tv/index.html",
);
const browser = await chromium.launch({ channel: "chrome" });
try {
  const page = await browser.newPage();
  page.setDefaultTimeout(6000);
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  const requests = [];
  page.on("request", (r) => requests.push(r.url()));
  await page.addInitScript(() => {
    window.actions = [];
    window.BoardTv = {
      postMessage(raw) {
        window.actions.push(JSON.parse(raw));
      },
    };
  });
  await page.goto(pathToFileURL(entry).href);
  await page.waitForFunction(() =>
    window.actions.some((m) => m.type === "ready"),
  );
  const send = (method, params) =>
    page.evaluate(
      (detail) => window.dispatchEvent(new CustomEvent("board-tv", { detail })),
      { method, params },
    );
  const key = (key) => send("tv.key", { key });
  const fixture = {
    id: "demo",
    title: "示例牌桌",
    players: "2 人",
    supported: [2],
    time: "10 分钟",
    age: 8,
    summary: "测试",
    art: "data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg'/%3E",
  };
  await send("tv.catalog", {
    games: [fixture, { ...fixture, id: "demo2", title: "另一款游戏" }],
  });
  await page.locator(".card").first().waitFor();
  await key("up");
  await key("select");
  assert.ok(
    await page.evaluate(() => window.actions.some((m) => m.type === "pair")),
  );
  await send("tv.open", { gameId: "demo2", target: "detail" });
  await page.locator("dialog[open]").waitFor();
  assert.equal(await page.locator("dialog h2").innerText(), "另一款游戏");
  await key("select");
  assert.ok(
    await page.evaluate(() =>
      window.actions.some((m) => m.type === "read" && m.id === "demo2"),
    ),
  );
  await key("back");
  await page.locator("dialog").waitFor({ state: "hidden" });
  await key("home");
  await key("right");
  assert.equal(await page.locator(".selected strong").innerText(), "回合计时");
  assert.equal(
    requests.some(
      (url) => url.endsWith("preview.json") || url.startsWith("http"),
    ),
    false,
  );
  assert.deepEqual(errors, []);
  console.log(
    "Bundled TV UI loaded offline. Catalog, pairing, keys, cast and reader bridge passed.",
  );
} finally {
  await browser.close();
}
