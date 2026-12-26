import { chromium } from "playwright-core";
import assert from "node:assert/strict";
const browser = await chromium.launch({ channel: "chrome" });
try {
  const page = await browser.newPage({
    viewport: { width: 1280, height: 720 },
  });
  page.setDefaultTimeout(10000);
  const errors = [];
  page.on("pageerror", (error) => errors.push(error));
  await page.goto("http://127.0.0.1:5178/tv/");
  await page.locator("h1").waitFor();
  await page.waitForLoadState("networkidle");
  await page.screenshot({ path: "../tmp/tv-home.png" });
  const cards = page.locator(".rail button");
  const count = await cards.count();
  for (let i = 1; i < count; i++) {
    await page.keyboard.press("ArrowRight");
    assert.equal(
      await page.locator("h1").innerText(),
      await cards.nth(i).innerText(),
    );
  }
  await page.keyboard.press("Enter");
  await page.locator("dialog").waitFor();
  await page.keyboard.press("Escape");
  assert.equal(
    await page.locator(":focus").innerText(),
    await cards.last().innerText(),
  );
  await page.keyboard.press("Home");
  assert.equal(
    await page.locator(":focus").innerText(),
    await cards.first().innerText(),
  );
  const remote = (detail) =>
    page.evaluate(
      (detail) => window.dispatchEvent(new CustomEvent("board-tv", { detail })),
      detail,
    );
  await remote({ method: "tv.key", params: { key: "right" } });
  assert.equal(
    await page.locator("h1").innerText(),
    await cards.nth(1).innerText(),
  );
  await remote({
    method: "tv.open",
    params: { gameId: "7-wonders-duel", target: "detail" },
  });
  await page.locator("dialog").waitFor();
  assert.equal(await page.locator("dialog h2").innerText(), "七大奇迹：对决");
  await remote({ method: "tv.key", params: { key: "back" } });
  assert.equal(
    await page.locator(":focus").innerText(),
    await cards.first().innerText(),
  );
  await page.route("**/preview.json", (r) => r.fulfill({ json: [] }));
  await page.reload();
  await page.getByText("暂无桌游").waitFor();
  await page.route("**/preview.json", (r) => r.abort());
  await page.keyboard.press("Enter");
  await page.getByText("无法加载桌游").waitFor();
  await page.unroute("**/preview.json");
  await page.keyboard.press("Enter");
  await page.locator("h1").waitFor();
  for (const width of [720, 1280, 1440, 1920]) {
    await page.setViewportSize({ width, height: Math.round((width * 9) / 16) });
    const info = await page.locator("article").boundingBox();
    const rail = await page.locator("section").boundingBox();
    assert.ok(info.y + info.height <= rail.y, "Home text overlaps game list");
    assert.ok(rail.y + rail.height <= page.viewportSize().height);
  }
  assert.deepEqual(errors, []);
  console.log(count, "games passed");
} finally {
  await browser.close();
}
