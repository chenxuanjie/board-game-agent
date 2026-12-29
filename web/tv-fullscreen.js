// Keep Flutter mounted, including its route stack and unsaved form state.
(() => {
  if (window.top !== window) return;

  const direct = new URLSearchParams(location.search).get("tv") === "1";
  const browser = matchMedia("(display-mode: fullscreen)");
  let active;
  let listener;
  // Only this same-origin frame can send UI actions to the Flutter workspace.
  window.boardTvListen = (handler) => {
    listener = handler;
    if (active?.loaded) listener?.("ready");
  };
  window.boardTvSend = (data) =>
    active?.frame.contentWindow?.postMessage(data, location.origin);
  window.boardTvOverlay = (visible) => {
    if (!active) return;
    active.frame.style.visibility = visible ? "hidden" : "visible";
    if (!visible) {
      active.frame.contentWindow?.focus();
      active.frame.contentWindow?.postMessage(
        JSON.stringify({ method: "tv.focus", params: {} }),
        location.origin,
      );
    }
  };
  window.addEventListener("message", (event) => {
    if (
      !active ||
      event.source !== active.frame.contentWindow ||
      event.origin !== location.origin ||
      typeof event.data !== "string" ||
      event.data.length > 1024 ||
      !event.data.startsWith("{")
    )
      return;
    listener?.(event.data);
  });

  function close() {
    if (!active) return;
    const { frame, previous, timeout } = active;
    active = null;
    clearTimeout(timeout);
    frame.remove();
    listener?.("closed");
    if (previous?.isConnected) previous.focus({ preventScroll: true });
  }

  function sync() {
    const element = document.fullscreenElement;
    const full = element
      ? element === document.documentElement
      : browser.matches;
    if (
      !direct &&
      (!full ||
        innerWidth < 720 ||
        innerHeight < 360 ||
        innerWidth <= innerHeight)
    ) {
      close();
      return;
    }
    if (active) return;

    const frame = document.createElement("iframe");
    frame.title = "桌游助手电视模式";
    frame.src = new URL("tv/index.html", document.baseURI).href;
    frame.style.cssText =
      "position:fixed;inset:0;width:100%;height:100%;border:0;background:#090706;z-index:2147483647;visibility:hidden";
    let previous = document.activeElement;
    while (previous?.shadowRoot?.activeElement) {
      previous = previous.shadowRoot.activeElement;
    }
    active = { frame, previous, timeout: setTimeout(close, 15000) };
    frame.addEventListener("load", () => {
      if (active?.frame !== frame) return;
      // A missing TV build may return the Flutter SPA fallback or a 404 page.
      if (!frame.contentDocument?.querySelector("#root")) {
        close();
        return;
      }
      clearTimeout(active.timeout);
      active.loaded = true;
      listener?.("ready");
      // Wait for Flutter to restore the account and choose the first screen.
    });
    document.body.append(frame);
  }

  browser.addEventListener("change", sync);
  document.addEventListener("fullscreenchange", sync);
  window.addEventListener("resize", sync);
  window.addEventListener("pageshow", sync);
  sync();
})();
