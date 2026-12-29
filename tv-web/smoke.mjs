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
  const baseUrl = process.env.TV_PREVIEW_URL || "http://127.0.0.1:5178/tv/";
  await page.goto(baseUrl);
  await page.locator(".home-stage h1").waitFor();
  await page.waitForLoadState("networkidle");
  await page.waitForTimeout(550);
  // Verify ambient layers (film grain, ember particle canvas, 3-layer spotlight)
  assert.equal(await page.locator(".cinema-grain").count(), 1);
  assert.equal(await page.locator(".ember-canvas").count(), 1);
  assert.equal(await page.locator(".spotlight-cone").count(), 1);
  await page.screenshot({ path: "../tmp/tv-amber.png" });

  const press = (key) => page.keyboard.press(key);
  const cards = page.locator(".card");
  const modal = page.locator("dialog");
  const selected = async (i) =>
    assert.equal(
      await cards.nth(i).evaluate((e) => e === document.activeElement),
      true,
    );

  await selected(0);
  await press("Enter");
  const matches = await page.locator(".games button").count();
  assert.ok(matches > 0);
  await press("ArrowLeft");
  await press("Enter");
  assert.match(await page.locator(".controls").innerText(), /3 人/);
  await press("ArrowLeft");
  await press("Enter");
  assert.match(await page.locator(".controls").innerText(), /2 人/);
  await press("ArrowRight");
  await press("ArrowRight");
  await press("Enter");
  await page.locator(".detail").waitFor();
  await press("Escape");
  await page.locator(".games").waitFor();
  await press("Escape");
  await selected(0);

  await press("ArrowRight");
  await press("Enter");
  await page.locator(".timer-ring-svg").waitFor();
  await press("Enter");
  await page.getByText("00:59").waitFor();
  await page.screenshot({ path: "../tmp/tv-timer.png" });
  await press("Enter");
  await press("Escape");
  await selected(1);

  await press("ArrowRight");
  await press("Enter");
  await page.locator(".compass-dial").waitFor();
  await press("ArrowLeft");
  await press("Enter");
  await press("ArrowRight");
  await press("Enter");
  await page.waitForFunction(() =>
    /^[1-3] 号位先手$/.test(
      document.querySelector("dialog output")?.textContent?.trim() || "",
    ),
  );
  await page.waitForTimeout(260);
  await page.screenshot({ path: "../tmp/tv-compass.png" });
  await press("Escape");
  await selected(2);

  await press("ArrowRight");
  await press("Enter");
  const games = page.locator(".games button");
  const count = await games.count();
  assert.ok(count >= matches);
  for (let i = 0; i < count; i++) {
    const title = await games.nth(i).locator("b").innerText();
    await games.nth(i).click();
    assert.equal(await page.locator("dialog h2").innerText(), title);
    await press("Escape");
    assert.equal(
      await games.nth(i).evaluate((e) => e === document.activeElement),
      true,
    );
  }
  await press("Escape");
  await selected(3);

  // Moving to bottom dock clears card selection (no dual-focus conflict)
  await press("ArrowDown");
  assert.equal(await page.locator(".card.selected").count(), 0);
  assert.equal(await page.locator(".dock.is-focused").count(), 1);
  await press("Enter");
  await page.locator(".detail").waitFor();
  await press("Escape");
  await press("ArrowUp");
  await selected(3);

  // Moving up to header status pill opens unified pairing view; Escape skips back
  await press("ArrowUp");
  assert.equal(await page.locator(".card.selected").count(), 0);
  assert.equal(await page.locator("#reopenPairingBtn.is-focused").count(), 1);
  await press("Enter");
  await page.locator("#pairingView .qr-matrix-svg").waitFor();
  await page.waitForTimeout(450);
  await page.screenshot({ path: "../tmp/tv-pairing.png" });
  await press("Escape");
  await page.locator("#homeView .card").first().waitFor();
  await page.waitForTimeout(350);

  await press("Home");
  await selected(0);

  const remote = (detail) =>
    page.evaluate(
      (detail) => window.dispatchEvent(new CustomEvent("board-tv", { detail })),
      detail,
    );
  await remote({ method: "tv.key", params: { key: "right" } });
  await selected(1);
  await remote({
    method: "tv.open",
    params: { gameId: "7-wonders-duel", target: "detail" },
  });
  await modal.waitFor();
  assert.equal(await page.locator("dialog h2").innerText(), "七大奇迹：对决");
  await remote({ method: "tv.key", params: { key: "back" } });
  await selected(1);

  await page.route("**/preview.json", (r) => r.fulfill({ json: [] }));
  await page.reload();
  await page.getByText("暂无桌游").waitFor();
  await page.route("**/preview.json", (r) => r.abort());
  await page.keyboard.press("Enter");
  await page.getByText("无法加载桌游").waitFor();
  await page.unroute("**/preview.json");
  await page.keyboard.press("Enter");
  await page.locator(".home-stage h1").waitFor();

  // Check 16:9 viewports plus 21:9 ultrawide for zero overlap and zero clipping
  const viewports = [
    { width: 720, height: 405 },
    { width: 1280, height: 720 },
    { width: 1440, height: 810 },
    { width: 1920, height: 1080 },
    { width: 2560, height: 1080 },
  ];
  for (const vp of viewports) {
    await page.setViewportSize(vp);
    await page.waitForTimeout(120);
    const info = await page.locator("article.stage-heading").boundingBox();
    const rail = await page.locator("section.rail").boundingBox();
    assert.ok(
      info.y + info.height <= rail.y + 1,
      `Home text overlaps card rail at ${vp.width}x${vp.height}`,
    );
    const footer = await page.locator("footer.home-footer").boundingBox();
    assert.ok(
      rail.y + rail.height <= footer.y + 1,
      `Card rail overlaps footer at ${vp.width}x${vp.height}`,
    );
    assert.ok(
      footer.y + footer.height <= vp.height + 1,
      `Footer clipped at ${vp.width}x${vp.height}`,
    );
  }
  assert.deepEqual(errors, []);
  console.log(count, "games passed (including pairing & ultrawide checks)");
} finally {
  await browser.close();
}
