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
  const page = await browser.newPage({ viewport: { width: 1280, height: 720 } });
  page.setDefaultTimeout(6000);
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  const requests = [];
  page.on("request", (r) => requests.push(r.url()));
  await page.addInitScript(() => {
    // Vendor WebViews may lack these APIs even with JS enabled.
    delete Array.prototype.flatMap;
    delete window.ResizeObserver;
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
  assert.ok(await page.evaluate(() =>
    window.actions.some((m) => m.type === "boot" && m.stage === "html" && m.version),
  ));
  const send = (method, params) =>
    page.evaluate(
      (detail) => window.dispatchEvent(new CustomEvent("board-tv", { detail })),
      { method, params },
    );
  const key = (key) => send("tv.key", { key });

  // Guest launches directly into unified pairing view with QR matrix
  const demoMatrix = "10".repeat(312) + "1";
  const guest = {
    platform: "android",
    initialView: "pairing",
    signedIn: false,
    displayName: "",
    phoneConnected: false,
    onlineLabel: null,
    mode: "account",
    lanSupported: true,
    accountPairing: {
      active: true,
      loading: false,
      connecting: false,
      approved: false,
      displayCode: "ABCD-2345",
      discoveryLabel: "5555",
      qrSize: 25,
      qrMatrix: demoMatrix,
      notice: null,
    },
    lanPairing: {
      active: false,
      available: false,
      address: null,
      code: null,
      qrSize: null,
      qrMatrix: null,
      pairedEvents: 0,
      notice: null,
    },
  };
  await send("tv.session", guest);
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
  await page.locator("#pairingView .qr-matrix-svg").waitFor();

  // Account sync may clear the ticket before the approval reaches the UI.
  const signedIn = {
    ...guest,
    signedIn: true,
    displayName: "测试玩家",
    accountPairing: { ...guest.accountPairing, active: false, qrMatrix: null },
  };
  await send("tv.session", signedIn);
  await page.locator(".card").first().waitFor();
  await send("tv.view", { view: "pairing" });
  await page.locator("#pairingView").waitFor();
  await page.waitForTimeout(1300);
  assert.ok(await page.locator("#pairingView").isVisible());

  await send("tv.session", guest);
  await page.locator("#pairingView .qr-matrix-svg").waitFor();
  await send("tv.session", {
    ...signedIn,
    accountPairing: { ...signedIn.accountPairing, approved: true },
  });
  await page.locator(".qr-paired-overlay.is-active").waitFor();
  await send("tv.session", signedIn);
  await page.locator(".card").first().waitFor();

  const lan = { ...guest, mode: "lan" };
  await send("tv.view", { view: "pairing" });
  await send("tv.session", lan);
  await page.locator("#pairingView").waitFor();
  await send("tv.session", {
    ...lan,
    phoneConnected: true,
    lanPairing: { ...lan.lanPairing, pairedEvents: 1 },
  });
  await page.locator(".card").first().waitFor();
  assert.equal(
    await page.evaluate(() =>
      window.actions.filter((m) => m.type === "pairing.close").length,
    ),
    3,
  );
  await send("tv.session", guest);
  await send("tv.view", { view: "pairing" });
  await page.locator("#pairingView .qr-matrix-svg").waitFor();

  // Pressing select skips pairing seamlessly into Home
  await key("select");
  await page.locator(".card").first().waitFor();
  assert.ok(
    await page.evaluate(() =>
      window.actions.some((m) => m.type === "pairing.close"),
    ),
  );

  // Moving up to status pill and selecting re-opens pairing view
  await key("up");
  await key("select");
  await page.locator("#pairingView").waitFor();
  assert.ok(
    await page.evaluate(() =>
      window.actions.some((m) => m.type === "pairing.open"),
    ),
  );
  await key("back");
  await page.locator(".card").first().waitFor();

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
  // The dialog restores focus on the next animation frame.
  await page.evaluate(() => new Promise((done) =>
    requestAnimationFrame(() => requestAnimationFrame(() => done())),
  ));
  await key("home");
  await page.locator(".card:focus").first().waitFor();
  await key("right");
  await page.locator(".selected strong", { hasText: "回合计时" }).waitFor();
  assert.equal(
    requests.some(
      (url) => url.endsWith("preview.json") || url.startsWith("http"),
    ),
    false,
  );
  assert.deepEqual(errors, []);
  await page.route("**/assets/*.js", (route) => route.abort());
  await page.reload();
  await page.waitForFunction(() =>
    window.actions.some((m) => m.type === "boot" && m.stage === "script"),
  );
  console.log(
    "Bundled TV UI loaded offline. Unified pairing, catalog, keys, cast and reader bridge passed.",
  );
} finally {
  await browser.close();
}
