import assert from "node:assert/strict";
import { chromium } from "playwright-core";

const browser = await chromium.launch({ channel: "chrome" });
try {
  const page = await browser.newPage({
    viewport: { width: 1280, height: 720 },
  });
  page.setDefaultTimeout(20000);
  const cdp = await page.context().newCDPSession(page);
  const { windowId } = await cdp.send("Browser.getWindowForTarget");
  const setMode = async (windowState) => {
    await cdp.send("Browser.setWindowBounds", {
      windowId,
      bounds: { windowState },
    });
    await page.waitForFunction(
      (expected) =>
        matchMedia("(display-mode: fullscreen)").matches === expected,
      windowState === "fullscreen",
    );
  };
  let starts = 0;
  let cancels = 0;
  await page.route("**/auth/browser/bootstrap", (route) =>
    route.fulfill({ json: { csrf_token: "fixture" } }),
  );
  await page.route("**/tv/start", (route) => {
    starts++;
    return route.fulfill({
      json: {
        code: "ABCD2345",
        device_key: "x".repeat(43),
        expires_in: 180,
        discovery_id: "11111111-2222-3333-4444-555555555555",
      },
    });
  });
  await page.route("**/tv/cancel", (route) => {
    cancels++;
    return route.fulfill({ json: { status: "cancelled" } });
  });
  await page.route("**/tv/poll", (route) =>
    route.fulfill({ json: { status: "pending" } }),
  );
  await page.goto(process.env.WEB_PREVIEW_URL || "http://127.0.0.1:8083/");
  const app = await page.waitForSelector("flutter-view");
  const tv = page.locator('iframe[title="桌游助手电视模式"]');
  const cards = tv.contentFrame().locator(".card");
  await page.waitForTimeout(2200);
  assert.equal(await tv.count(), 0);
  // Open the Flutter search page on the 1280px home layout.
  await page.mouse.click(1201, 40);
  await page.waitForSelector("input:focus", { state: "attached" });
  await page.keyboard.type("cabo");
  const input = page.locator("input:focus");
  const original = page.url();
  async function skipLogin(expected) {
    await tv.waitFor({ state: "attached" });
    await page.waitForTimeout(950);
    assert.equal(starts, expected);
    assert.equal(await tv.isVisible(), false);
    if (expected === 1 && process.env.TV_LOGIN_SCREENSHOT)
      await page.screenshot({ path: process.env.TV_LOGIN_SCREENSHOT });
    await page.keyboard.press("Enter");
    await cards.first().waitFor();
    assert.equal(cancels, expected);
  }
  await setMode("fullscreen");
  await skipLogin(1);
  await page.keyboard.press("ArrowRight");
  await cards.nth(1).and(tv.contentFrame().locator(".selected")).waitFor();
  await page.keyboard.press("Enter");
  await tv.contentFrame().locator("dialog[open]").waitFor();
  await setMode("normal");
  await tv.waitFor({ state: "detached" });
  assert.equal(page.url(), original);
  assert.ok(await app.evaluate((e) => e.isConnected));
  assert.equal(await input.inputValue(), "cabo");
  await page.keyboard.type("2");
  assert.equal(await input.inputValue(), "cabo2");
  await page.setViewportSize({ width: 600, height: 900 });
  await setMode("fullscreen");
  await page.waitForTimeout(350);
  assert.equal(await tv.count(), 0);
  await setMode("normal");
  await page.setViewportSize({ width: 1280, height: 720 });
  await setMode("fullscreen");
  await skipLogin(2);
  await cdp.send("Emulation.setDeviceMetricsOverride", {
    width: 710,
    height: 400,
    deviceScaleFactor: 1,
    mobile: false,
  });
  assert.ok(
    await page.evaluate(() => matchMedia("(display-mode: fullscreen)").matches),
  );
  await tv.waitFor({ state: "detached" });
  await setMode("normal");
  await page.setViewportSize({ width: 1280, height: 720 });
  await cdp.send("Emulation.setDeviceMetricsOverride", {
    width: 1280,
    height: 720,
    deviceScaleFactor: 1,
    mobile: false,
  });
  await page.evaluate(() =>
    document.querySelector("flutter-view").requestFullscreen(),
  );
  assert.equal(await tv.count(), 0);
  await page.evaluate(() => document.exitFullscreen());
  await page.evaluate(() => document.documentElement.requestFullscreen());
  await skipLogin(3);
  await tv.contentFrame().getByText("连接手机", { exact: true }).click();
  await tv.waitFor({ state: "hidden" });
  await page.waitForTimeout(700);
  await page.keyboard.press("Enter");
  await cards.first().waitFor();
  await tv.contentFrame().locator(".dock").click();
  await tv.contentFrame().getByText("阅读规则书", { exact: true }).click();
  await tv.waitFor({ state: "hidden" });
  await page.waitForTimeout(1200);
  await page.keyboard.press("Escape");
  await cards.first().waitFor();
  await page.evaluate(() => document.exitFullscreen());
  await tv.waitFor({ state: "detached" });
  assert.equal(await input.inputValue(), "cabo2");
  console.log(
    "Fullscreen, page state, keyboard, viewport and element checks passed",
  );
} finally {
  await browser.close();
}
