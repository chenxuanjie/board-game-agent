import {
  useCallback,
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
} from "react";
import { createRoot } from "react-dom/client";
import { FirstPlayerCompass } from "./compass";
import { EmberCanvas } from "./ember";
import { icons } from "./icons";
import { PairingView } from "./pairing";
import {
  hosted,
  previewSession,
  tellHost,
  type FocusZone,
  type Game,
  type Panel,
  type TvSessionState,
  type ViewMode,
} from "./types";
import "./home.css";

if (window.parent !== window) {
  window.addEventListener("message", (event) => {
    if (
      event.source !== window.parent ||
      event.origin !== location.origin ||
      typeof event.data !== "string"
    )
      return;
    try {
      window.dispatchEvent(
        new CustomEvent("board-tv", { detail: JSON.parse(event.data) }),
      );
    } catch {}
  });
}

const tools = [
  ["COLLECTION", "PLAYABLE GAMES", "可玩桌游", "按同桌人数挑选适合的游戏"],
  ["TIMER", "ROUND TIMER", "回合计时", "为每轮讨论或行动设置倒计时"],
  ["RITUAL TOOL", "FIRST PLAYER", "先手决定器", "黄铜罗盘随机抽签，定夺首家"],
  ["CODEX", "GAME LIBRARY", "桌游资料库", "浏览全部桌游，查阅介绍与规则"],
] as const;

const panels: Panel[] = ["matches", "timer", "draw", "all"];

const keys: Record<string, string> = {
  ArrowRight: "right",
  ArrowLeft: "left",
  ArrowUp: "up",
  ArrowDown: "down",
  Enter: "select",
  Home: "home",
  Backspace: "back",
  Escape: "back",
  GoBack: "back",
};

const pad = (n: number) => String(n).padStart(2, "0");

function shortGameName(title: string) {
  const cut = title.split(/[：:]/)[0];
  return cut.length > 7 ? cut.slice(0, 7) + "…" : cut;
}

function Clock() {
  const [now, setNow] = useState(new Date());
  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 10000);
    return () => clearInterval(id);
  }, []);
  return (
    <time className="live-clock">
      {pad(now.getHours())}:{pad(now.getMinutes())}
    </time>
  );
}

function Timer({ onFinish }: { onFinish: () => void }) {
  const [duration, setDuration] = useState(60);
  const [remaining, setRemaining] = useState(60);
  const [end, setEnd] = useState(0);
  const finishedRef = useRef(false);

  useEffect(() => {
    if (!end) return;
    finishedRef.current = false;
    const id = setInterval(() => {
      const left = Math.max(0, Math.ceil((end - Date.now()) / 1000));
      setRemaining(left);
      if (!left) {
        setEnd(0);
        if (!finishedRef.current) {
          finishedRef.current = true;
          onFinish();
        }
      }
    }, 200);
    return () => clearInterval(id);
  }, [end, onFinish]);

  const radius = 84;
  const circumference = 2 * Math.PI * radius;
  const ratio = duration > 0 ? Math.max(0, Math.min(1, remaining / duration)) : 0;
  const dashOffset = circumference * (1 - ratio);
  const urgent = remaining > 0 && remaining <= 10 && end > 0;

  return (
    <div className="timer-stage">
      <div className={`timer-ring-wrap ${urgent ? "is-urgent" : ""}`}>
        <svg className="timer-ring-svg" viewBox="0 0 200 200" aria-hidden="true">
          <defs>
            <linearGradient id="timerGoldGrad" x1="0%" y1="0%" x2="100%" y2="100%">
              <stop offset="0%" stopColor="#FFF5DF" />
              <stop offset="50%" stopColor="#F6D28B" />
              <stop offset="100%" stopColor="#D48430" />
            </linearGradient>
          </defs>
          <circle
            cx="100"
            cy="100"
            r={radius}
            fill="none"
            stroke="rgba(248, 213, 138, 0.12)"
            strokeWidth="5"
          />
          <circle
            cx="100"
            cy="100"
            r={radius}
            fill="none"
            stroke="url(#timerGoldGrad)"
            strokeWidth="5.5"
            strokeLinecap="round"
            strokeDasharray={circumference}
            strokeDashoffset={dashOffset}
            transform="rotate(-90 100 100)"
            className="timer-ring-progress"
          />
        </svg>
        <output className="timer-output">
          {remaining
            ? pad(Math.floor(remaining / 60)) + ":" + pad(remaining % 60)
            : "时间到"}
        </output>
      </div>

      <div className="controls timer-controls">
        <button
          type="button"
          data-start
          className="btn-amber-gold timer-primary-btn"
          onClick={() => {
            const seconds = remaining || duration;
            setRemaining(seconds);
            setEnd(end ? 0 : Date.now() + seconds * 1000);
          }}
        >
          {end ? "暂停" : "开始"}
        </button>
        {[30, 60, 180].map((n) => (
          <button
            type="button"
            key={n}
            className={`skip-remote-btn timer-preset-btn ${
              duration === n ? "is-active" : ""
            }`}
            onClick={() => {
              setEnd(0);
              setDuration(n);
              setRemaining(n);
            }}
          >
            {n} 秒
          </button>
        ))}
      </div>
      <p className="timer-hint">切换时长或退出计时器将重置本轮计时。</p>
    </div>
  );
}

function HomeView({
  games,
  session,
  visible,
  interactive,
  onOpenPairing,
  onParallaxChange,
  onPanelOpenChange,
  onToast,
  toast,
}: {
  games: Game[];
  session: TvSessionState;
  visible: boolean;
  interactive: boolean;
  onOpenPairing: () => void;
  onParallaxChange: (x: number) => void;
  onPanelOpenChange: (open: boolean) => void;
  onToast: (message: string) => void;
  toast: { text: string; visible: boolean };
}) {
  const [chosen, pick] = useState(games[0]);
  const current = games.find((g) => g.id === chosen.id) ?? games[0];
  const [players, setPlayers] = useState(2);
  const [winner, draw] = useState(0);
  const [focusZone, setFocusZone] = useState<FocusZone>("cards");
  const [focusedCard, setFocusedCard] = useState(0);
  const [panel, show] = useState<Panel | null>(null);
  const [parent, setParent] = useState<Panel | null>(null);
  const [spotlight, setSpotlight] = useState({ left: "15.5%", opacity: 1 });
  const [ripple, setRipple] = useState<{ idx: number; seq: number } | null>(
    null,
  );

  const stageRef = useRef<HTMLDivElement>(null);
  const dialogRef = useRef<HTMLDialogElement>(null);
  const railRef = useRef<HTMLElement>(null);
  const dockRef = useRef<HTMLButtonElement>(null);
  const statusPillRef = useRef<HTMLButtonElement>(null);

  const matched = games.filter((g) => g.supported.includes(players));
  const limit = games.reduce((max, game) => Math.max(max, ...game.supported), 2);
  const list = panel === "matches" ? matched : games;
  const previewChips = matched.slice(0, 2).map((g) => shortGameName(g.title));

  const statusText = session.signedIn
    ? session.phoneConnected
      ? `${session.displayName || "手机"} 已连控 · 管理`
      : `${session.displayName || "已登录"} · 等待手机连控`
    : session.phoneConnected
      ? "局域网手机已连控 · 换机扫码"
      : "遥控器直连 · 点击扫码连控";

  const triggerRipple = useCallback((idx: number) => {
    setRipple((prev) => ({ idx, seq: (prev?.seq ?? 0) + 1 }));
  }, []);

  const focusCurrentTarget = useCallback(
    (zone: FocusZone = focusZone, cardIndex: number = focusedCard) => {
      if (!interactive) return;
      if (zone === "header") {
        statusPillRef.current?.focus({ preventScroll: true });
      } else if (zone === "dock") {
        dockRef.current?.focus({ preventScroll: true });
      } else {
        const cards = railRef.current?.querySelectorAll("button");
        cards?.[cardIndex]?.focus({ preventScroll: true });
      }
    },
    [focusZone, focusedCard, interactive],
  );

  const updateSpotlight = useCallback(() => {
    if (focusZone !== "cards") {
      setSpotlight({ left: "50%", opacity: 0.52 });
      onParallaxChange(0);
      return;
    }
    const stage = stageRef.current;
    const card = railRef.current?.querySelectorAll("button")?.[focusedCard];
    if (!stage || !card) return;
    const stageRect = stage.getBoundingClientRect();
    const cardRect = card.getBoundingClientRect();
    if (cardRect.width <= 0 || stageRect.width <= 0) return;
    const centerX = cardRect.left + cardRect.width / 2 - stageRect.left;
    setSpotlight({ left: `${centerX.toFixed(1)}px`, opacity: 1 });
    onParallaxChange((focusedCard - 1.5) * -14);
  }, [focusZone, focusedCard, onParallaxChange]);

  const back = useCallback(() => {
    const next = panel === "detail" ? parent : null;
    show(next);
    setParent(null);
    if (!next) {
      requestAnimationFrame(() => focusCurrentTarget());
    }
  }, [panel, parent, focusCurrentTarget]);

  const openDetail = useCallback(
    (g: Game, from: Panel | null, announce = false) => {
      pick(g);
      setParent(from);
      show("detail");
      if (announce) {
        onToast(`已将今夜主桌切换为《${g.title}》`);
      }
    },
    [onToast],
  );

  const report = useCallback(() => {
    tellHost("state", {
      view: "home",
      id: current.id,
      panel: !!panel,
      screen:
        panel === "detail"
          ? "detail"
          : panel === "all" || panel === "matches"
            ? "catalog"
            : "discover",
    });
  }, [current.id, panel]);

  useEffect(() => {
    onPanelOpenChange(!!panel);
    return () => onPanelOpenChange(false);
  }, [panel, onPanelOpenChange]);

  useLayoutEffect(() => {
    updateSpotlight();
  }, [updateSpotlight, visible]);

  useEffect(() => {
    const stage = stageRef.current;
    if (!stage) return;
    const onResize = () => updateSpotlight();
    window.addEventListener("resize", onResize);
    let observer: ResizeObserver | null = null;
    if (typeof ResizeObserver !== "undefined") {
      observer = new ResizeObserver(onResize);
      observer.observe(stage);
    }
    return () => {
      window.removeEventListener("resize", onResize);
      observer?.disconnect();
    };
  }, [updateSpotlight]);

  useEffect(() => {
    if (!interactive) {
      if (dialogRef.current?.open) {
        dialogRef.current.close();
        show(null);
        setParent(null);
      }
      return;
    }
    report();
    focusCurrentTarget();
    const id = window.setTimeout(() => {
      updateSpotlight();
    }, 60);
    return () => window.clearTimeout(id);
  }, [interactive, report, focusCurrentTarget, updateSpotlight]);

  useLayoutEffect(() => {
    if (!interactive) return;
    report();
    const modal = dialogRef.current;
    if (!modal) return;
    if (!panel) {
      if (modal.open) modal.close();
      return;
    }
    if (!modal.open) modal.showModal();
    (
      modal.querySelector<HTMLButtonElement>("[data-current], [data-start]") ??
      modal.querySelector<HTMLButtonElement>(".games button") ??
      modal.querySelector<HTMLButtonElement>("button")
    )?.focus();
  }, [interactive, panel, current, report]);

  const navigateRef = useRef<(key: string) => void>(() => {});
  const remoteOpenRef = useRef<(gameId: string) => void>(() => {});
  const refocusRef = useRef<() => void>(() => {});

  navigateRef.current = (key: string) => {
    if (!interactive) return;
    if (key === "resume") {
      report();
      focusCurrentTarget();
      return;
    }
    const cards = railRef.current?.querySelectorAll("button");
    if (!cards?.length) return;

    if (key === "home") {
      if (dialogRef.current?.open) dialogRef.current.close();
      show(null);
      setParent(null);
      setFocusZone("cards");
      setFocusedCard(0);
      cards[0]?.focus({ preventScroll: true });
      return;
    }
    if (key === "back") {
      if (panel) {
        back();
      } else if (focusZone !== "cards") {
        setFocusZone("cards");
        cards[focusedCard]?.focus({ preventScroll: true });
      }
      return;
    }

    const active = document.activeElement;
    if (key === "select") {
      if (active instanceof HTMLButtonElement) {
        active.click();
      } else if (!panel) {
        if (focusZone === "dock") dockRef.current?.click();
        else if (focusZone === "header") statusPillRef.current?.click();
        else cards[focusedCard]?.click();
      }
      return;
    }

    const delta =
      key === "right" || key === "down"
        ? 1
        : key === "left" || key === "up"
          ? -1
          : 0;
    if (!delta) return;

    if (panel) {
      const modal = dialogRef.current!;
      const vertical = key === "up" || key === "down";
      if (panel === "detail" && vertical) {
        const body = modal.querySelector(".detail-summary");
        if (body) body.scrollTop += delta * body.clientHeight * 0.8;
        return;
      }
      const buttons = Array.from(modal.querySelectorAll("button")).filter(
        (b) => !b.disabled,
      );
      const i = buttons.indexOf(active as HTMLButtonElement);
      const step = vertical && active?.closest(".games") ? 3 : 1;
      buttons[
        Math.min(buttons.length - 1, Math.max(0, i + delta * step))
      ]?.focus();
      return;
    }

    if (focusZone === "header") {
      setFocusZone("cards");
      cards[focusedCard]?.focus({ preventScroll: true });
      return;
    }
    if (focusZone === "dock") {
      if (key === "up") {
        setFocusZone("cards");
        cards[focusedCard]?.focus({ preventScroll: true });
      }
      return;
    }
    if (key === "up") {
      setFocusZone("header");
      statusPillRef.current?.focus({ preventScroll: true });
      return;
    }
    if (key === "down") {
      setFocusZone("dock");
      dockRef.current?.focus({ preventScroll: true });
      return;
    }
    const nextCard = (focusedCard + delta + cards.length) % cards.length;
    setFocusZone("cards");
    setFocusedCard(nextCard);
    cards[nextCard]?.focus({ preventScroll: true });
  };

  remoteOpenRef.current = (gameId: string) => {
    const game = games.find((g) => g.id === gameId);
    if (game) {
      triggerRipple(3);
      openDetail(game, null, true);
    }
  };

  refocusRef.current = () => {
    if (!interactive) return;
    if (panel && dialogRef.current?.open) {
      const modal = dialogRef.current;
      (
        modal.querySelector<HTMLButtonElement>("[data-current], [data-start]") ??
        modal.querySelector<HTMLButtonElement>("button")
      )?.focus();
    } else {
      focusCurrentTarget();
    }
  };

  useEffect(() => {
    function onKeyDown(e: KeyboardEvent) {
      if (!interactive) return;
      const key = keys[e.key];
      if (!key) return;
      if (key === "back" && !panel && focusZone === "cards") return;
      e.preventDefault();
      if (e.repeat && (key === "select" || key === "back")) return;
      navigateRef.current(key);
    }
    function onBridge(e: Event) {
      const action = (e as CustomEvent).detail;
      if (action?.method === "tv.key") navigateRef.current(action.params?.key);
      if (action?.method === "tv.focus") refocusRef.current();
      if (action?.method === "tv.open" && action.params?.target === "detail") {
        remoteOpenRef.current(action.params.gameId);
      }
    }
    window.addEventListener("keydown", onKeyDown);
    window.addEventListener("board-tv", onBridge);
    return () => {
      window.removeEventListener("keydown", onKeyDown);
      window.removeEventListener("board-tv", onBridge);
    };
  }, [interactive, panel, focusZone]);

  const modalSubLabel =
    panel === "matches"
      ? `COLLECTION · 今夜可玩桌游库`
      : panel === "timer"
        ? "ROUND TIMER · 回合讨论与行动计时"
        : panel === "draw"
          ? "RITUAL TOOL · 黄铜星盘抽签"
          : panel === "all"
            ? "CODEX · 全部桌游馆藏"
            : panel === "detail"
              ? "GAME DETAIL · 桌游详情与规则"
              : "";

  const handleTimerFinish = useCallback(() => {
    onToast("本轮回合计时已结束");
  }, [onToast]);

  const handleCompassWinner = useCallback(
    (seat: number) => {
      draw(seat);
      onToast(`先手已定：${seat} 号位玩家`);
    },
    [onToast],
  );

  return (
    <div
      ref={stageRef}
      id="homeView"
      className={`tv-stage-view home-stage ${visible ? "is-visible" : "is-hidden"}`}
      aria-hidden={!visible}
    >
      {/* 三层戏剧级暖金体积聚光灯 */}
      <div
        className="light spotlight-beam"
        style={{ left: spotlight.left, opacity: spotlight.opacity }}
        aria-hidden="true"
      >
        <div className="spotlight-ceiling" />
        <div className="spotlight-cone" />
        <div className="spotlight-core" />
      </div>

      <header className="home-header">
        <div className="home-brand">
          <div className="brand-jewel seal">
            <svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
              <circle cx="12" cy="5.8" r="2.7" />
              <path d="M12 9.2c-2.6 0-5.4 1.3-6.6 2.8-.6.7-.3 1.9.6 2.2l2.3.7-1.5 4.4c-.3.9.4 1.8 1.3 1.8h2.2c.6 0 1.1-.4 1.2-1l.5-2.1.5 2.1c.1.6.6 1 1.2 1h2.2c.9 0 1.6-.9 1.3-1.8l-1.5-4.4 2.3-.7c.9-.3 1.2-1.5.6-2.2-1.2-1.5-4-2.8-6.6-2.8z" />
            </svg>
          </div>
          <div className="home-brand-copy">
            <div className="home-brand-title">
              <b>EMBER TABLE</b>
              <small>客厅主桌</small>
            </div>
            <div className="context">
              {players} 人局　·　当前选定《{current.title}》
            </div>
          </div>
        </div>

        <button
          ref={statusPillRef}
          id="reopenPairingBtn"
          type="button"
          className={`status-pill ${focusZone === "header" ? "is-focused" : ""}`}
          onFocus={() => setFocusZone("header")}
          onClick={onOpenPairing}
          title="打开或切换手机扫码连控"
        >
          <span
            className={`live-dot status-dot ${
              session.phoneConnected ? "is-connected" : ""
            }`}
          />
          <span className="status-pill-text">{statusText}</span>
          <span className="status-pill-divider" aria-hidden="true" />
          <Clock />
        </button>
      </header>

      <div className="home-center">
        <article className="stage-heading">
          <div>
            <span className="eyebrow">TONIGHT'S ATELIER · 围炉开桌</span>
            <h1>今晚，想从哪里开始？</h1>
          </div>
          <div className="count">
            <span>当前焦点</span>
            <em className="serif-num">
              {focusZone === "cards"
                ? `${pad(focusedCard + 1)} / 04`
                : focusZone === "dock"
                  ? "主桌 / 04"
                  : "连控 / 04"}
            </em>
          </div>
        </article>

        <section className="rail" ref={railRef} aria-label="桌面工具">
          {tools.map(([tag, en, title, desc], i) => {
            const isSelected = focusZone === "cards" && i === focusedCard;
            const isRippling = ripple?.idx === i;
            return (
              <button
                key={en}
                type="button"
                className={"card" + (isSelected ? " selected" : "")}
                onFocus={() => {
                  setFocusZone("cards");
                  setFocusedCard(i);
                }}
                onMouseEnter={(e) => {
                  setFocusZone("cards");
                  setFocusedCard(i);
                  e.currentTarget.focus({ preventScroll: true });
                }}
                onClick={(e) => {
                  setFocusZone("cards");
                  setFocusedCard(i);
                  e.currentTarget.focus({ preventScroll: true });
                  triggerRipple(i);
                  show(panels[i]);
                }}
              >
                {/* 卡片四层光学质感：顶部受光 + 底部余温 + 拉丝流光 + 确认涟漪 */}
                <div className="top-volumetric-sheen" aria-hidden="true" />
                <div className="bottom-hearth-wash" aria-hidden="true" />
                <div className="metallic-sweep" aria-hidden="true" />
                <div
                  key={isRippling ? `r-${ripple.seq}` : `r-idle-${i}`}
                  className={`remote-ripple ${isRippling ? "burst" : ""}`}
                  aria-hidden="true"
                />

                <span className="top card-layer">
                  <em className="serif-num">{pad(i + 1)}</em>
                  <small className={i === 1 ? "badge-with-dot" : undefined}>
                    {i === 1 && <span className="badge-dot live-dot" />}
                    {tag}
                  </small>
                </span>

                <div className="art-slot card-layer">{icons[i]}</div>

                <div className="card-bottom card-layer">
                  <span className="en">{en}</span>
                  <strong>{title}</strong>
                  <span className="card-desc">{desc}</span>
                  <span className="note">
                    <span className="note-inner">
                      {i === 0 ? (
                        <>
                          <span className="note-chips">
                            {previewChips.map((chip) => (
                              <span key={chip} className="note-chip">
                                {chip}
                              </span>
                            ))}
                          </span>
                          <span className="note-meta">
                            {matched.length} 款适配 {players}人
                          </span>
                        </>
                      ) : i === 1 ? (
                        <>
                          <span className="note-meta">30秒 · 60秒 · 180秒</span>
                          <span className="note-cta">计时 →</span>
                        </>
                      ) : i === 2 ? (
                        <>
                          <span className="note-meta">
                            {winner ? `先手 · ${winner} 号位` : `已就座 ${players} 席`}
                          </span>
                          <span className="note-cta">抽选 →</span>
                        </>
                      ) : (
                        <>
                          <span className="note-meta">
                            馆藏 {games.length} 款桌游
                          </span>
                          <span className="note-cta">查阅 →</span>
                        </>
                      )}
                    </span>
                  </span>
                </div>
              </button>
            );
          })}
        </section>
      </div>

      <footer className="home-footer">
        <button
          type="button"
          className={`dock ${focusZone === "dock" ? "is-focused" : ""}`}
          ref={dockRef}
          onFocus={() => setFocusZone("dock")}
          onMouseEnter={(e) => {
            setFocusZone("dock");
            e.currentTarget.focus({ preventScroll: true });
          }}
          onClick={() => openDetail(current, null)}
        >
          <img src={current.art} alt="" />
          <span className="dock-copy">
            <span className="dock-title-row">
              <span className="ember-core" aria-hidden="true" />
              <b>{current.title}</b>
            </span>
            <span className="dock-meta">
              {current.players}　·　{current.time}
              {current.age ? "　·　" + current.age + " 岁以上" : ""}
            </span>
          </span>
          <small>↓　查看详情</small>
        </button>

        <div className="key-hints">
          <span>
            <kbd>←</kbd> <kbd>→</kbd> 切换牌卡
          </span>
          <span>
            <kbd>OK</kbd> 确认
          </span>
          <span>
            <kbd>↓</kbd> 当前桌游
          </span>
          <span>
            <kbd>↑</kbd> 扫码连控
          </span>
          <span>
            <kbd>Esc</kbd> 返回
          </span>
        </div>
      </footer>

      <dialog
        ref={dialogRef}
        aria-labelledby="title"
        onCancel={(e) => {
          e.preventDefault();
          back();
        }}
        onClick={(e) => {
          if (e.target === dialogRef.current) back();
        }}
      >
        <div className="top dialog-header">
          <div className="dialog-heading">
            <p className="eyebrow dialog-sub">{modalSubLabel}</p>
            <h2 id="title">
              {panel === "detail"
                ? current.title
                : tools[panels.indexOf(panel!)]?.[2]}
            </h2>
          </div>
          <div className="dialog-header-actions">
            {hosted && panel === "detail" && (
              <button
                type="button"
                data-start
                className="btn-amber-gold dialog-primary-cta"
                onClick={() => tellHost("read", { id: current.id })}
              >
                阅读规则书
              </button>
            )}
            <button
              type="button"
              className="skip-remote-btn dialog-close-btn"
              onClick={back}
            >
              <span>返回</span>
              <kbd>ESC</kbd>
            </button>
          </div>
        </div>

        {(panel === "matches" || panel === "draw") && (
          <div className="controls player-stepper">
            <button
              type="button"
              className="skip-remote-btn stepper-btn"
              aria-label="减少人数"
              onClick={() => {
                const next = Math.max(2, players - 1);
                setPlayers(next);
                draw(0);
              }}
            >
              −
            </button>
            <span className="stepper-value">{players} 人</span>
            <button
              type="button"
              className="skip-remote-btn stepper-btn"
              aria-label="增加人数"
              onClick={() => {
                const next = Math.min(limit, players + 1);
                setPlayers(next);
                draw(0);
              }}
            >
              ＋
            </button>
          </div>
        )}

        {panel === "timer" && <Timer onFinish={handleTimerFinish} />}

        {panel === "draw" && (
          <FirstPlayerCompass
            players={players}
            winner={winner}
            onWinner={handleCompassWinner}
          />
        )}

        {(panel === "matches" || panel === "all") && (
          <div className="games">
            {list.map((g) => {
              const isCurrent = g.id === current.id;
              const fits = g.supported.includes(players);
              return (
                <button
                  type="button"
                  key={g.id}
                  data-current={isCurrent ? true : undefined}
                  className={`game-tile ${isCurrent ? "is-current" : ""} ${
                    !fits && panel === "all" ? "is-dimmed" : ""
                  }`}
                  onClick={() => openDetail(g, panel, !isCurrent)}
                >
                  <div className="game-tile-media">
                    <img src={g.art} alt="" />
                    <span
                      className={`game-tile-pill ${fits ? "is-fit" : ""}`}
                    >
                      {fits ? `适配 ${players} 人` : g.players}
                    </span>
                  </div>
                  <b>{g.title}</b>
                  <span className="game-tile-meta">
                    <span>
                      {g.players} · {g.time}
                    </span>
                    <span className="game-tile-status">
                      {isCurrent ? "当前主桌 ✓" : "查看 →"}
                    </span>
                  </span>
                </button>
              );
            })}
            {!list.length && (
              <p className="games-empty">暂无适合 {players} 人的桌游</p>
            )}
          </div>
        )}

        {panel === "detail" && (
          <div className="detail">
            <div className="detail-media">
              <img src={current.art} alt="" />
            </div>
            <div className="detail-info">
              <span className="detail-category">{current.category}</span>
              <div className="detail-meta-row">
                <span className="detail-chip">{current.players}</span>
                <span className="detail-chip">{current.time}</span>
                {current.age ? (
                  <span className="detail-chip">{current.age} 岁以上</span>
                ) : null}
              </div>
              <p className="detail-summary">
                {current.summary || current.intro}
              </p>
            </div>
          </div>
        )}

        <div
          role="status"
          aria-live="polite"
          className={`sync-toast ${toast.visible ? "is-visible" : ""}`}
        >
          <span className="sync-toast-dot" aria-hidden="true" />
          <span>{toast.text}</span>
        </div>
      </dialog>
    </div>
  );
}

function App() {
  const [games, setGames] = useState<Game[]>([]);
  const [status, setStatus] = useState("正在加载桌游…");
  const [attempt, retry] = useState(0);
  const [session, setSession] = useState<TvSessionState>(previewSession);
  const [sessionReady, setSessionReady] = useState(!hosted);
  const [view, setView] = useState<ViewMode>(() =>
    !hosted && new URLSearchParams(location.search).get("view") === "pairing"
      ? "pairing"
      : "home",
  );
  const [stagePhase, setStagePhase] = useState<
    "visible" | "exiting" | "entering"
  >("visible");
  const [openedFromHome, setOpenedFromHome] = useState(false);
  const [parallaxX, setParallaxX] = useState(0);
  const [panelOpen, setPanelOpen] = useState(false);
  const [toast, setToast] = useState<{ text: string; visible: boolean }>({
    text: "",
    visible: false,
  });

  const initializedView = useRef(false);
  const viewRef = useRef<ViewMode>(view);
  const transitionTimer = useRef<number | null>(null);
  const toastTimer = useRef<number | null>(null);
  const lastConnected = useRef(false);
  viewRef.current = view;

  const showToast = useCallback((message: string) => {
    if (!message) return;
    if (toastTimer.current !== null) {
      window.clearTimeout(toastTimer.current);
    }
    setToast({ text: message, visible: true });
    toastTimer.current = window.setTimeout(() => {
      toastTimer.current = null;
      setToast((prev) => ({ ...prev, visible: false }));
    }, 2600);
  }, []);

  const transitionTo = useCallback((next: ViewMode) => {
    if (transitionTimer.current !== null) {
      window.clearTimeout(transitionTimer.current);
      transitionTimer.current = null;
    }
    if (viewRef.current === next) {
      setStagePhase("visible");
      return;
    }
    if (next === "pairing") setParallaxX(0);
    const reduced =
      typeof matchMedia === "function" &&
      matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (reduced) {
      setView(next);
      setStagePhase("visible");
      return;
    }
    setStagePhase("exiting");
    transitionTimer.current = window.setTimeout(() => {
      transitionTimer.current = null;
      setView(next);
      setStagePhase("entering");
      requestAnimationFrame(() => {
        requestAnimationFrame(() => setStagePhase("visible"));
      });
    }, 220);
  }, []);

  useEffect(
    () => () => {
      if (transitionTimer.current !== null) {
        window.clearTimeout(transitionTimer.current);
      }
      if (toastTimer.current !== null) {
        window.clearTimeout(toastTimer.current);
      }
    },
    [],
  );

  const enterHome = useCallback(
    (paired = false) => {
      const wasInitial = !openedFromHome;
      setOpenedFromHome(false);
      tellHost("pairing.close");
      transitionTo("home");
      if (paired) {
        showToast(
          session.phoneConnected
            ? "手机已连控 · 欢迎回到客厅主牌台"
            : "电视已登录 · 请在手机「连接电视」中选择本设备",
        );
      } else if (wasInitial) {
        showToast("已跳过扫码 · 当前为遥控器直连模式");
      }
    },
    [openedFromHome, session.phoneConnected, showToast, transitionTo],
  );

  const openPairing = useCallback(() => {
    setOpenedFromHome(true);
    tellHost("pairing.open");
    transitionTo("pairing");
  }, [transitionTo]);

  useEffect(() => {
    if (hosted) {
      function onBridge(event: Event) {
        const message = (event as CustomEvent).detail;
        if (message?.method === "tv.session" && message.params) {
          const next = message.params as TvSessionState;
          if (
            next.phoneConnected &&
            !lastConnected.current &&
            initializedView.current &&
            viewRef.current === "home"
          ) {
            showToast(
              next.displayName
                ? `${next.displayName} 的手机已连控大屏`
                : "手机已连控大屏",
            );
          }
          lastConnected.current = next.phoneConnected;
          setSession(next);
          setSessionReady(true);
          if (!initializedView.current) {
            initializedView.current = true;
            setOpenedFromHome(false);
            setView(next.initialView === "pairing" ? "pairing" : "home");
            setStagePhase("visible");
          }
          return;
        }
        if (message?.method === "tv.view" && message.params?.view) {
          transitionTo(
            message.params.view === "pairing" ? "pairing" : "home",
          );
          return;
        }
        if (
          message?.method === "tv.catalog" &&
          Array.isArray(message.params?.games)
        ) {
          setGames(message.params.games);
          setStatus(message.params.games.length ? "" : "暂无桌游");
          setSessionReady(true);
        }
      }
      window.addEventListener("board-tv", onBridge);
      tellHost(attempt ? "retry" : "ready");
      return () => window.removeEventListener("board-tv", onBridge);
    }

    if (import.meta.env.MODE === "production") {
      location.replace("/?tv=1");
      return;
    }

    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 10000);
    setStatus("正在加载桌游…");
    fetch("./preview.json", { signal: controller.signal })
      .then((response) => response.json())
      .then((data) => {
        if (!Array.isArray(data)) throw new Error();
        setGames(data);
        setStatus(data.length ? "" : "暂无桌游");
      })
      .catch(() => setStatus("无法加载桌游"))
      .finally(() => clearTimeout(timeout));
    return () => {
      clearTimeout(timeout);
      controller.abort();
    };
  }, [attempt, showToast, transitionTo]);

  // Keyboard & remote navigation while on PairingView
  const pairingNavRef = useRef<(key: string) => void>(() => {});
  pairingNavRef.current = (key: string) => {
    if (view !== "pairing") return;
    if (key === "back" || key === "home") {
      enterHome(false);
      return;
    }
    const container = document.getElementById("pairingView");
    if (!container) return;
    const buttons = Array.from(
      container.querySelectorAll<HTMLButtonElement>("button:not(:disabled)"),
    );
    if (!buttons.length) return;
    const active = document.activeElement as HTMLButtonElement | null;
    if (key === "select") {
      if (active && container.contains(active)) active.click();
      else
        container
          .querySelector<HTMLButtonElement>("[data-pairing-primary]")
          ?.click();
      return;
    }
    const delta =
      key === "right" || key === "down"
        ? 1
        : key === "left" || key === "up"
          ? -1
          : 0;
    if (!delta) return;
    const idx = active ? buttons.indexOf(active) : -1;
    const nextIdx = idx < 0 ? 0 : (idx + delta + buttons.length) % buttons.length;
    buttons[nextIdx]?.focus({ preventScroll: true });
  };

  useEffect(() => {
    if (view !== "pairing") return;
    tellHost("state", { view: "pairing", panel: false, screen: "discover" });
    function onKeyDown(e: KeyboardEvent) {
      const key = keys[e.key];
      if (!key) return;
      e.preventDefault();
      if (e.repeat && (key === "select" || key === "back")) return;
      pairingNavRef.current(key);
    }
    function onBridge(e: Event) {
      const action = (e as CustomEvent).detail;
      if (action?.method === "tv.key") pairingNavRef.current(action.params?.key);
      if (action?.method === "tv.focus") {
        document
          .querySelector<HTMLButtonElement>(
            "#pairingView [data-pairing-primary]",
          )
          ?.focus({ preventScroll: true });
      }
    }
    window.addEventListener("keydown", onKeyDown);
    window.addEventListener("board-tv", onBridge);
    return () => {
      window.removeEventListener("keydown", onKeyDown);
      window.removeEventListener("board-tv", onBridge);
    };
  }, [view]);

  const stageVisible = stagePhase === "visible";
  const stageInteractive = stagePhase !== "exiting";

  return (
    <main className="tv-root">
      {/* 暗室投影三层环境：暮光琥珀暖黑画布 + 电影胶片颗粒 + 香槟金微尘粒子场 */}
      <div className="twilight-atmosphere" aria-hidden="true" />
      <div className="cinema-grain" aria-hidden="true" />
      <EmberCanvas parallaxX={parallaxX} paused={panelOpen} />

      {sessionReady && view === "pairing" && (
        <PairingView
          session={session}
          openedFromHome={openedFromHome}
          visible={stageVisible}
          onSkip={() => enterHome(false)}
          onPairedComplete={() => enterHome(true)}
        />
      )}

      {sessionReady && view === "home" && games.length > 0 && (
        <HomeView
          games={games}
          session={session}
          visible={stageVisible}
          interactive={stageInteractive}
          onOpenPairing={openPairing}
          onParallaxChange={setParallaxX}
          onPanelOpenChange={setPanelOpen}
          onToast={showToast}
          toast={toast}
        />
      )}

      {view === "home" && (!sessionReady || games.length === 0) && (
        <div className="status" role="status">
          <span className="status-message">{status}</span>
          <div className="status-actions">
            {hosted && (
              <button
                type="button"
                className="skip-remote-btn"
                onClick={openPairing}
              >
                扫码连控手机
              </button>
            )}
            {status !== "正在加载桌游…" && (
              <button
                type="button"
                className="btn-amber-gold"
                autoFocus
                onClick={() => retry(attempt + 1)}
              >
                重试
              </button>
            )}
          </div>
        </div>
      )}

      {/* 顶部悬浮暗琉璃轻反馈光带（弹层关闭时显示于主舞台顶层） */}
      {!panelOpen && (
        <div
          id="syncToast"
          role="status"
          aria-live="polite"
          className={`sync-toast ${toast.visible ? "is-visible" : ""}`}
        >
          <span className="sync-toast-dot" aria-hidden="true" />
          <span>{toast.text}</span>
        </div>
      )}
    </main>
  );
}

createRoot(document.getElementById("root")!).render(<App />);
