import { useEffect, useMemo, useRef, useState } from "react";
import { hosted, tellHost, type PairingMode, type TvSessionState } from "./types";

function MeepleMark({ className }: { className?: string }) {
  return (
    <svg
      className={className}
      viewBox="0 0 24 24"
      fill="currentColor"
      aria-hidden="true"
    >
      <circle cx="12" cy="5.8" r="2.7" />
      <path d="M12 9.2c-2.6 0-5.4 1.3-6.6 2.8-.6.7-.3 1.9.6 2.2l2.3.7-1.5 4.4c-.3.9.4 1.8 1.3 1.8h2.2c.6 0 1.1-.4 1.2-1l.5-2.1.5 2.1c.1.6.6 1 1.2 1h2.2c.9 0 1.6-.9 1.3-1.8l-1.5-4.4 2.3-.7c.9-.3 1.2-1.5.6-2.2-1.2-1.5-4-2.8-6.6-2.8z" />
    </svg>
  );
}

function buildPreviewMatrix(): { size: number; matrix: string } {
  const size = 29;
  const rows: string[] = [];
  for (let r = 0; r < size; r++) {
    let row = "";
    for (let c = 0; c < size; c++) {
      const inFinder =
        (r < 8 && c < 8) ||
        (r < 8 && c >= size - 8) ||
        (r >= size - 8 && c < 8);
      if (inFinder) {
        row += "0";
        continue;
      }
      if (r === 6 && c >= 8 && c < size - 8) {
        row += c % 2 === 0 ? "1" : "0";
        continue;
      }
      if (c === 6 && r >= 8 && r < size - 8) {
        row += r % 2 === 0 ? "1" : "0";
        continue;
      }
      if (r >= 20 && r <= 24 && c >= 20 && c <= 24) {
        const dr = Math.abs(r - 22);
        const dc = Math.abs(c - 22);
        row += Math.max(dr, dc) === 2 || (dr === 0 && dc === 0) ? "1" : "0";
        continue;
      }
      let n = (r * 73856093) ^ (c * 19349663) ^ 0x5f3759df;
      n = Math.imul((n >> 13) ^ n, 1274126177);
      n = (n >> 16) ^ n;
      row += Math.abs(n) % 100 < 52 ? "1" : "0";
    }
    rows.push(row);
  }
  return { size, matrix: rows.join("") };
}

const FALLBACK_PREVIEW_QR = buildPreviewMatrix();

function QrDotMatrix({
  size,
  matrix,
  label,
}: {
  size: number;
  matrix: string;
  label: string;
}) {
  const cell = 10;
  const viewSize = size * cell;
  const dots = useMemo(() => {
    const points: Array<{ cx: number; cy: number }> = [];
    const center = (size - 1) / 2;
    const logoRadius = size * 0.135;
    for (let r = 0; r < size; r++) {
      for (let c = 0; c < size; c++) {
        const inFinder =
          (r < 7 && c < 7) ||
          (r < 7 && c >= size - 7) ||
          (r >= size - 7 && c < 7);
        if (inFinder) continue;
        if (Math.hypot(r - center, c - center) < logoRadius) continue;
        if (matrix[r * size + c] === "1") {
          points.push({
            cx: c * cell + cell / 2,
            cy: r * cell + cell / 2,
          });
        }
      }
    }
    return points;
  }, [size, matrix]);

  const finders: Array<[number, number]> = [
    [0, 0],
    [size - 7, 0],
    [0, size - 7],
  ];

  return (
    <div className="qr-matrix-wrap">
      <svg
        className="qr-matrix-svg"
        viewBox={`0 0 ${viewSize} ${viewSize}`}
        xmlns="http://www.w3.org/2000/svg"
        role="img"
        aria-label={label}
      >
        <g className="qr-dot-group">
          {dots.map((pt, idx) => (
            <circle
              key={idx}
              cx={pt.cx}
              cy={pt.cy}
              r={cell * 0.375}
              fill="var(--qr-dot-color)"
            />
          ))}
          {finders.map(([col, row], idx) => {
            const cx = (col + 3.5) * cell;
            const cy = (row + 3.5) * cell;
            return (
              <g key={`f-${idx}`}>
                <circle
                  cx={cx}
                  cy={cy}
                  r={cell * 3.0}
                  fill="none"
                  stroke="var(--qr-dot-color)"
                  strokeWidth={cell * 0.92}
                />
                <circle
                  cx={cx}
                  cy={cy}
                  r={cell * 1.48}
                  fill="var(--qr-dot-color)"
                />
              </g>
            );
          })}
        </g>
      </svg>
      <div className="qr-center-badge" aria-hidden="true">
        <MeepleMark className="qr-center-icon" />
      </div>
    </div>
  );
}

export function PairingView({
  session,
  openedFromHome,
  visible,
  onSkip,
  onPairedComplete,
}: {
  session: TvSessionState;
  openedFromHome: boolean;
  visible: boolean;
  onSkip: () => void;
  onPairedComplete: () => void;
}) {
  const rootRef = useRef<HTMLDivElement>(null);
  const [confirmSignOut, setConfirmSignOut] = useState(false);
  const [celebrating, setCelebrating] = useState(false);
  const [celebrateName, setCelebrateName] = useState("");
  const lastLanEvents = useRef(session.lanPairing.pairedEvents);

  const isLan = session.lanSupported && session.mode === "lan";
  const isSignedInWebStatus = !isLan && session.signedIn;

  useEffect(() => {
    const primary = rootRef.current?.querySelector<HTMLButtonElement>(
      "[data-pairing-primary]",
    );
    primary?.focus({ preventScroll: true });
  }, []);

  // Trigger smooth paired celebration & transition on account login approval
  useEffect(() => {
    if (!visible || celebrating) return;
    if (session.accountPairing.approved) {
      setCelebrateName(session.displayName || "手机");
      setCelebrating(true);
      const timer = window.setTimeout(() => {
        onPairedComplete();
      }, 900);
      return () => window.clearTimeout(timer);
    }
  }, [
    visible,
    celebrating,
    session.accountPairing.approved,
    session.displayName,
    onPairedComplete,
  ]);

  // Trigger smooth paired celebration & transition on Android TV LAN pairing
  useEffect(() => {
    if (!visible) {
      lastLanEvents.current = session.lanPairing.pairedEvents;
      return;
    }
    if (session.lanPairing.pairedEvents > lastLanEvents.current && !celebrating) {
      lastLanEvents.current = session.lanPairing.pairedEvents;
      setCelebrateName("局域网手机");
      setCelebrating(true);
      const timer = window.setTimeout(() => {
        onPairedComplete();
      }, 900);
      return () => window.clearTimeout(timer);
    }
  }, [visible, celebrating, session.lanPairing.pairedEvents, onPairedComplete]);

  // Keep confirmSignOut clean if account signs out
  useEffect(() => {
    if (!session.signedIn) setConfirmSignOut(false);
  }, [session.signedIn]);

  const activeQr = isLan
    ? session.lanPairing.qrMatrix && session.lanPairing.qrSize
      ? {
          size: session.lanPairing.qrSize,
          matrix: session.lanPairing.qrMatrix,
        }
      : null
    : session.accountPairing.qrMatrix && session.accountPairing.qrSize
      ? {
          size: session.accountPairing.qrSize,
          matrix: session.accountPairing.qrMatrix,
        }
      : !hosted
        ? FALLBACK_PREVIEW_QR
        : null;

  const statusPillText = celebrating
    ? `${celebrateName} 已连接 · 正在点亮牌台`
    : session.accountPairing.connecting
      ? "正在确认手机授权…"
      : isLan
        ? session.lanPairing.available
          ? "局域网直连 · 同一 Wi-Fi 扫码"
          : "正在寻找局域网…"
        : isSignedInWebStatus
          ? session.phoneConnected
            ? `${session.displayName || "已登录"} · 手机已连控`
            : `${session.displayName || "已登录"} · 等待手机连控`
          : "客厅大屏 · 等待手机连控";

  const codeCaption = isLan
    ? session.lanPairing.notice ??
      (session.lanPairing.available
        ? `配对码 ${session.lanPairing.code}`
        : "正在寻找局域网，请检查电视网络")
    : isSignedInWebStatus
      ? session.onlineLabel
        ? `在线设备 · ${session.onlineLabel}`
        : "大屏已在线"
      : session.accountPairing.notice ??
        (session.accountPairing.connecting
          ? "正在确认连接…"
          : session.accountPairing.loading
            ? "正在获取登录二维码…"
            : session.accountPairing.displayCode
              ? `配对码 ${session.accountPairing.displayCode}`
              : "请使用桌游助手扫码");

  const subCaption = isLan
    ? session.lanPairing.address
      ? `局域网地址 · ${session.lanPairing.address}`
      : "两端需连接同一 Wi-Fi（TCP 8765）"
    : isSignedInWebStatus
      ? "在手机端登录同一账号，打开「连接电视」选择本设备即可遥控与投送"
      : session.accountPairing.discoveryLabel
        ? `附近设备 · ${session.accountPairing.discoveryLabel}`
        : "打开手机「桌游助手」→「连接电视」扫码";

  function switchMode(mode: PairingMode) {
    setConfirmSignOut(false);
    tellHost("pairing.mode", { mode });
  }

  function handleSignOut() {
    if (!confirmSignOut) {
      setConfirmSignOut(true);
      return;
    }
    setConfirmSignOut(false);
    tellHost("account.signOut");
  }

  return (
    <div
      ref={rootRef}
      id="pairingView"
      className={`tv-stage-view pairing-stage ${visible ? "is-visible" : "is-hidden"}`}
      aria-hidden={!visible}
    >
      {/* 扫码页顶栏：品牌徽章 + 呼吸状态胶囊 + 右上角快捷跳过 */}
      <header className="pairing-header">
        <div className="brand-cluster">
          <div className="brand-jewel">
            <MeepleMark className="brand-jewel-icon" />
          </div>
          <span className="brand-name">EMBER TABLE</span>
          <span className="pairing-status-badge">
            <span
              className={`live-dot status-dot ${
                session.phoneConnected || celebrating ? "is-connected" : ""
              }`}
            />
            <span>{statusPillText}</span>
          </span>
        </div>

        <button
          type="button"
          className="skip-remote-btn pairing-top-skip"
          onClick={onSkip}
        >
          <span>{openedFromHome ? "返回牌台" : "跳过扫码，直接进入牌台"}</span>
          <kbd>ESC</kbd>
        </button>
      </header>

      {/* 中央双栏：左文引导 + 右侧暖金发光圆点二维码 */}
      <section className="pairing-body" aria-label="手机扫码连接">
        <div className="pairing-guide">
          <p className="eyebrow">
            {isLan
              ? "LAN DIRECT PAIRING · 局域网直连"
              : "PHONE REMOTE PAIRING · 双屏联动"}
          </p>
          <h1 className="pairing-headline">
            <span>{isSignedInWebStatus ? "大屏账号已就绪" : "用手机扫码连接"}</span>
            <span>
              {isSignedInWebStatus ? "随时用手机接管牌桌" : "实时掌控今夜牌桌"}
            </span>
          </h1>

          {session.lanSupported && (
            <div className="mode-tabs" role="tablist" aria-label="连接方式">
              <button
                type="button"
                role="tab"
                aria-selected={!isLan}
                className={`mode-tab ${!isLan ? "is-active" : ""}`}
                onClick={() => switchMode("account")}
              >
                {session.signedIn ? "账号状态" : "扫码登录账号"}
              </button>
              <button
                type="button"
                role="tab"
                aria-selected={isLan}
                className={`mode-tab ${isLan ? "is-active" : ""}`}
                onClick={() => switchMode("lan")}
              >
                局域网扫码直连
              </button>
            </div>
          )}

          <ol className="pairing-steps">
            {isLan ? (
              <>
                <li>
                  <span className="step-num">1</span>
                  <p>
                    确保手机与电视连接同一 Wi-Fi 网络，打开「桌游助手」并进入「连接电视」
                  </p>
                </li>
                <li>
                  <span className="step-num">2</span>
                  <p>
                    扫描右侧二维码或输入 6 位局域网配对码，即可遥控大屏与投送桌游规则书
                  </p>
                </li>
              </>
            ) : isSignedInWebStatus ? (
              <>
                <li>
                  <span className="step-num">1</span>
                  <p>
                    当前已登录账号「{session.displayName || "当前用户"}」，大屏保持在线可发现状态
                  </p>
                </li>
                <li>
                  <span className="step-num">2</span>
                  <p>
                    在手机端打开「桌游助手 → 连接电视」，选择在线设备即可实时遥控或投送规则书
                  </p>
                </li>
              </>
            ) : (
              <>
                <li>
                  <span className="step-num">1</span>
                  <p>
                    在手机上打开已登录的「桌游助手」，进入「连接电视」页面
                  </p>
                </li>
                <li>
                  <span className="step-num">2</span>
                  <p>
                    扫描右侧二维码或输入 8 位配对码，确认后即可用手机遥控牌台、投送桌游与规则书
                  </p>
                </li>
              </>
            )}
          </ol>

          <div className="pairing-actions">
            <button
              type="button"
              data-pairing-primary
              className="btn-amber-gold pairing-primary-btn"
              onClick={onSkip}
            >
              {openedFromHome ? "返回客厅主牌台 →" : "暂不连接，先用遥控器逛逛 →"}
            </button>

            {!isSignedInWebStatus && !session.accountPairing.connecting && (
              <button
                type="button"
                className="skip-remote-btn pairing-secondary-btn"
                onClick={() => tellHost("pairing.refresh")}
              >
                {activeQr ? "刷新二维码" : "重试获取"}
              </button>
            )}

            {isLan && session.lanPairing.available && (
              <button
                type="button"
                className="skip-remote-btn pairing-secondary-btn"
                onClick={() => tellHost("pairing.revokeLan")}
              >
                解除局域网配对
              </button>
            )}

            {session.signedIn && (
              <button
                type="button"
                className={`skip-remote-btn pairing-secondary-btn ${
                  confirmSignOut ? "is-danger" : ""
                }`}
                onClick={handleSignOut}
              >
                {confirmSignOut ? "再次确认退出账号" : "退出电视账号"}
              </button>
            )}
          </div>
        </div>

        {/* 右侧：暮光琥珀暖光发光二维码（或已登录在线卡） */}
        <div className="pairing-qr-col">
          <div className="qr-aura-wrap">
            <div className="qr-halo-layer" aria-hidden="true" />
            <div
              className={`qr-card ${
                celebrating || session.phoneConnected ? "is-connected-glow" : ""
              }`}
            >
              <div className="qr-shimmer" aria-hidden="true" />
              <div
                className={`remote-ripple ${celebrating ? "burst" : ""}`}
                aria-hidden="true"
              />

              {/* 四角高定暖金发光弧线 */}
              <svg
                className="qr-corner-arcs"
                viewBox="0 0 360 360"
                fill="none"
                aria-hidden="true"
              >
                <path
                  d="M 16 64 L 16 42 A 26 26 0 0 1 42 16 L 64 16"
                  stroke="var(--corner-tl)"
                  strokeWidth="4.2"
                  strokeLinecap="round"
                />
                <path
                  d="M 296 16 L 318 16 A 26 26 0 0 1 344 42 L 344 64"
                  stroke="var(--corner-tr)"
                  strokeWidth="4.2"
                  strokeLinecap="round"
                />
                <path
                  d="M 16 296 L 16 318 A 26 26 0 0 0 42 344 L 64 344"
                  stroke="var(--corner-bl)"
                  strokeWidth="4.2"
                  strokeLinecap="round"
                />
                <path
                  d="M 296 344 L 318 344 A 26 26 0 0 0 344 318 L 344 296"
                  stroke="var(--corner-br)"
                  strokeWidth="4.2"
                  strokeLinecap="round"
                />
              </svg>

              {isSignedInWebStatus ? (
                <div className="qr-signed-panel">
                  <div className="qr-signed-emblem">
                    <MeepleMark className="qr-signed-icon" />
                  </div>
                  <strong className="qr-signed-name">
                    {session.displayName || "已登录账号"}
                  </strong>
                  <span
                    className={`qr-signed-chip ${
                      session.phoneConnected ? "is-connected" : ""
                    }`}
                  >
                    <span
                      className={`live-dot status-dot ${
                        session.phoneConnected ? "is-connected" : ""
                      }`}
                    />
                    {session.phoneConnected ? "手机已连控" : "在线待连控"}
                  </span>
                </div>
              ) : activeQr && !session.accountPairing.connecting ? (
                <QrDotMatrix
                  size={activeQr.size}
                  matrix={activeQr.matrix}
                  label={isLan ? "局域网配对二维码" : "电视扫码登录二维码"}
                />
              ) : (
                <div className="qr-placeholder">
                  {session.accountPairing.loading ||
                  session.accountPairing.connecting ||
                  (isLan && !session.lanPairing.available) ? (
                    <span className="qr-spinner" aria-hidden="true" />
                  ) : (
                    <MeepleMark className="qr-placeholder-icon" />
                  )}
                  <span className="qr-placeholder-text">
                    {session.accountPairing.connecting
                      ? "正在确认授权…"
                      : session.accountPairing.loading
                        ? "生成二维码中…"
                        : isLan
                          ? "等待局域网就绪…"
                          : "二维码暂不可用"}
                  </span>
                </div>
              )}

              {/* 扫码连接成功庆祝覆层 */}
              <div
                className={`qr-paired-overlay ${celebrating ? "is-active" : ""}`}
                aria-live="polite"
              >
                <div className="qr-paired-check">
                  <svg
                    viewBox="0 0 24 24"
                    fill="none"
                    stroke="currentColor"
                    strokeWidth="2.2"
                    strokeLinecap="round"
                    strokeLinejoin="round"
                  >
                    <path d="M20 6L9 17l-5-5" />
                  </svg>
                </div>
                <p className="qr-paired-title">{celebrateName} 已连控</p>
                <p className="qr-paired-sub">正在为您点亮客厅主牌台…</p>
              </div>
            </div>
          </div>

          <p className="qr-code-caption" role="status" aria-live="polite">
            {codeCaption}
          </p>
          <p className="qr-sub-caption">{subCaption}</p>
        </div>
      </section>

      {/* 底部遥控器快捷跳过入口 */}
      <footer className="pairing-footer">
        <button
          type="button"
          className="skip-remote-btn pairing-bottom-skip"
          onClick={onSkip}
        >
          <svg
            className="chevron-float"
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            strokeWidth="2.2"
            strokeLinecap="round"
            strokeLinejoin="round"
            aria-hidden="true"
          >
            <path d="M6 9l6 6 6-6" />
          </svg>
          <span>
            {openedFromHome
              ? "按返回键或点击此处回到客厅主牌台"
              : "跳过扫码 · 使用遥控器直接进入首页"}
          </span>
        </button>
      </footer>
    </div>
  );
}
