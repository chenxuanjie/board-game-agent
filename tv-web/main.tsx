import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { icons } from "./icons";
import "./home.css";

type Game = {
  id: string;
  title: string;
  subtitle: string;
  players: string;
  supported: number[];
  time: string;
  age: number | null;
  category: string;
  intro: string;
  summary: string;
  art: string;
};

declare global {
  interface Window {
    BoardTv?: { postMessage(message: string): void };
  }
}
const hosted = !!window.BoardTv || window.parent !== window;
function tellHost(type: string, fields: Record<string, unknown> = {}) {
  const data = JSON.stringify({ type, ...fields });
  if (window.BoardTv) window.BoardTv.postMessage(data);
  else if (window.parent !== window)
    window.parent.postMessage(data, location.origin);
}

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
  ["RITUAL TOOL", "FIRST PLAYER", "先手决定器", "随机抽取座位，决定谁先开始"],
  ["CODEX", "GAME LIBRARY", "桌游资料库", "浏览全部桌游，查阅游戏介绍"],
];
const pad = (n: number) => String(n).padStart(2, "0");

function Clock() {
  const [now, setNow] = useState(new Date());
  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 10000);
    return () => clearInterval(id);
  }, []);
  return (
    <time>
      {pad(now.getHours())}:{pad(now.getMinutes())}
    </time>
  );
}

function Timer() {
  const [remaining, setRemaining] = useState(60);
  const [end, setEnd] = useState(0);
  useEffect(() => {
    if (!end) return;
    const id = setInterval(() => {
      const left = Math.max(0, Math.ceil((end - Date.now()) / 1000));
      setRemaining(left);
      if (!left) setEnd(0);
    }, 200);
    return () => clearInterval(id);
  }, [end]);
  return (
    <>
      <output>
        {remaining
          ? pad(Math.floor(remaining / 60)) + ":" + pad(remaining % 60)
          : "时间到"}
      </output>
      <div className="controls">
        <button
          data-start
          onClick={() => {
            const seconds = remaining || 60;
            setRemaining(seconds);
            setEnd(end ? 0 : Date.now() + seconds * 1000);
          }}
        >
          {end ? "暂停" : "开始"}
        </button>
        {[30, 60, 180].map((n) => (
          <button
            key={n}
            onClick={() => {
              setEnd(0);
              setRemaining(n);
            }}
          >
            {n} 秒
          </button>
        ))}
      </div>
      <p>切换时长或退出计时器将重置本轮计时。</p>
    </>
  );
}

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
type Panel = "matches" | "timer" | "draw" | "all" | "detail";
const panels: Panel[] = ["matches", "timer", "draw", "all"];

function Home({ games }: { games: Game[] }) {
  const [chosen, pick] = useState(games[0]);
  const current = games.find((g) => g.id === chosen.id) ?? games[0];
  const [players, setPlayers] = useState(2);
  const [winner, draw] = useState(0);
  const [focus, setFocus] = useState(0);
  const [panel, show] = useState<Panel | null>(null);
  const [parent, setParent] = useState<Panel | null>(null);
  const dialog = useRef<HTMLDialogElement>(null);
  const rail = useRef<HTMLElement>(null);
  const dock = useRef<HTMLButtonElement>(null);
  const pair = useRef<HTMLButtonElement>(null);
  const matched = games.filter((g) => g.supported.includes(players));
  const limit = Math.max(2, ...games.flatMap((g) => g.supported));
  const list = panel === "matches" ? matched : games;
  const notes = [
    matched.length + " 款适合 " + players + " 人",
    "30 秒 · 60 秒 · 180 秒",
    winner ? "先手 · " + winner + " 号位" : players + " 位玩家",
    games.length + " 款桌游",
  ];
  function back() {
    show(panel === "detail" ? parent : null);
    setParent(null);
  }
  function openDetail(g: Game, from: Panel | null) {
    pick(g);
    setParent(from);
    show("detail");
  }

  function report() {
    tellHost("state", {
      id: current.id,
      panel: !!panel,
      screen:
        panel === "detail"
          ? "detail"
          : panel === "all" || panel === "matches"
            ? "catalog"
            : "discover",
    });
  }
  useLayoutEffect(() => {
    report();
    const modal = dialog.current!;
    if (!panel) {
      modal.close();
      return;
    }
    if (!modal.open) modal.showModal();
    (
      modal.querySelector<HTMLButtonElement>("[data-current], [data-start]") ??
      modal.querySelector<HTMLButtonElement>(".games button") ??
      modal.querySelector<HTMLButtonElement>("button")
    )?.focus();
  }, [panel, current]);

  useEffect(() => {
    function navigate(key: string) {
      if (key === "resume") {
        report();
        return;
      }
      const cards = rail.current!.querySelectorAll("button");
      if (key === "home") {
        dialog.current!.close();
        show(null);
        setParent(null);
        cards[0].focus();
        return;
      }
      if (key === "back") {
        if (panel) back();
        else cards[focus].focus();
        return;
      }
      const active = document.activeElement;
      if (key === "select") {
        if (active instanceof HTMLButtonElement) active.click();
        else if (!panel) cards[focus].click();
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
        const modal = dialog.current!;
        const vertical = key === "up" || key === "down";
        if (panel === "detail" && vertical) {
          const body = modal.querySelector("p")!;
          body.scrollTop += delta * body.clientHeight * 0.8;
          return;
        }
        const buttons = Array.from(modal.querySelectorAll("button"));
        const i = buttons.indexOf(active as HTMLButtonElement);
        const step = vertical && active?.closest(".games") ? 3 : 1;
        buttons[
          Math.min(buttons.length - 1, Math.max(0, i + delta * step))
        ]?.focus();
      } else if (active === pair.current) cards[focus].focus();
      else if (key === "up" && active !== dock.current && pair.current)
        pair.current.focus();
      else if (key === "down") dock.current!.focus();
      else if (key === "up" || active === dock.current) cards[focus].focus();
      else cards[focus + delta]?.focus();
    }
    function move(e: KeyboardEvent) {
      const key = keys[e.key];
      if (
        !key ||
        (key === "back" && !panel && document.activeElement !== dock.current)
      )
        return;
      e.preventDefault();
      if (e.repeat && (key === "select" || key === "back")) return;
      navigate(key);
    }
    function remote(e: Event) {
      const action = (e as CustomEvent).detail;
      if (action?.method === "tv.key") navigate(action.params?.key);
      if (action?.method === "tv.open" && action.params?.target === "detail") {
        const game = games.find((g) => g.id === action.params.gameId);
        if (game) openDetail(game, null);
      }
    }
    window.addEventListener("keydown", move);
    window.addEventListener("board-tv", remote);
    return () => {
      window.removeEventListener("keydown", move);
      window.removeEventListener("board-tv", remote);
    };
  });

  return (
    <main>
      <div className="light" style={{ left: 15.5 + focus * 23 + "%" }} />
      <header>
        <div className="seal">
          <svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
            <circle cx="12" cy="5" r="3" />
            <path d="M12 9Q6 9 4 13L9 15L7 21H11L12 18L13 21H17L15 15L20 13Q18 9 12 9" />
          </svg>
        </div>
        <div>
          <b>桌游助手</b> <small>客厅主桌</small>
          <div className="context">
            {players} 人局　·　当前选定《{current.title}》
          </div>
        </div>
        <Clock />
        {hosted && (
          <button ref={pair} onClick={() => tellHost("pair")}>
            连接手机
          </button>
        )}
      </header>
      <article>
        <div>
          <span className="eyebrow">TONIGHT'S ATELIER · 围炉开桌</span>
          <h1>今晚，想从哪里开始？</h1>
        </div>
        <div className="count">
          当前焦点　<em>{pad(focus + 1)} / 04</em>
        </div>
      </article>
      <section className="rail" ref={rail} aria-label="桌面工具">
        {tools.map(([tag, en, title, desc], i) => (
          <button
            key={en}
            autoFocus={i === 0}
            className={"card" + (i === focus ? " selected" : "")}
            onFocus={() => setFocus(i)}
            onClick={(e) => {
              e.currentTarget.focus();
              show(panels[i]);
            }}
          >
            <span className="top">
              <em>{pad(i + 1)}</em>
              <small>{tag}</small>
            </span>
            {icons[i]}
            <span className="en">{en}</span>
            <strong>{title}</strong>
            <span>{desc}</span>
            <span className="note">
              {notes[i]} <b>→</b>
            </span>
          </button>
        ))}
      </section>
      <footer>
        <button
          className="dock"
          ref={dock}
          onClick={() => openDetail(current, null)}
        >
          <img src={current.art} alt="" />
          <span>
            <b>{current.title}</b>
            <br />
            {current.players}　·　{current.time}
            {current.age && "　·　" + current.age + " 岁以上"}
          </span>
          <small>↓　查看详情</small>
        </button>
        <div>
          <kbd>←</kbd> <kbd>→</kbd> 切换牌卡　　<kbd>OK</kbd> 确认　　
          <kbd>Esc</kbd> 返回
        </div>
      </footer>

      <dialog
        ref={dialog}
        aria-labelledby="title"
        onCancel={(e) => {
          e.preventDefault();
          back();
        }}
      >
        <div className="top">
          <h2 id="title">
            {panel === "detail"
              ? current.title
              : tools[panels.indexOf(panel!)]?.[2]}
          </h2>
          {hosted && panel === "detail" && (
            <button
              data-start
              onClick={() => tellHost("read", { id: current.id })}
            >
              阅读规则书
            </button>
          )}
          <button onClick={back}>返回</button>
        </div>
        {(panel === "matches" || panel === "draw") && (
          <div className="controls">
            <button
              aria-label="减少人数"
              onClick={() => {
                setPlayers(Math.max(2, players - 1));
                draw(0);
              }}
            >
              −
            </button>
            {players} 人
            <button
              aria-label="增加人数"
              onClick={() => {
                setPlayers(Math.min(limit, players + 1));
                draw(0);
              }}
            >
              ＋
            </button>
          </div>
        )}
        {panel === "timer" && <Timer />}
        {panel === "draw" && (
          <>
            <output>{winner ? winner + " 号位先手" : "按座位顺序编号"}</output>
            <button
              data-start
              onClick={() => draw(1 + Math.floor(Math.random() * players))}
            >
              {winner ? "再抽一次" : "抽取先手"}
            </button>
          </>
        )}
        {(panel === "matches" || panel === "all") && (
          <div className="games">
            {list.map((g) => (
              <button
                key={g.id}
                data-current={g === current ? true : undefined}
                onClick={() => openDetail(g, panel)}
              >
                <img src={g.art} alt="" />
                <b>{g.title}</b>
                {g.players} · {g.time}
              </button>
            ))}
            {!list.length && <p>暂无适合该人数的桌游</p>}
          </div>
        )}
        {panel === "detail" && (
          <div className="detail">
            <img src={current.art} alt="" />
            <div>
              <b>{current.category}</b>
              <h3>
                {current.players}　·　{current.time}
                {current.age && "　·　" + current.age + " 岁以上"}
              </h3>
              <p>{current.summary || current.intro}</p>
            </div>
          </div>
        )}
      </dialog>
    </main>
  );
}
function App() {
  const [games, setGames] = useState<Game[]>([]);
  const [status, setStatus] = useState("正在加载桌游…");
  const [attempt, retry] = useState(0);
  useEffect(() => {
    if (hosted) {
      function catalog(event: Event) {
        const message = (event as CustomEvent).detail;
        if (
          message?.method !== "tv.catalog" ||
          !Array.isArray(message.params?.games)
        )
          return;
        setGames(message.params.games);
        setStatus(message.params.games.length ? "" : "暂无桌游");
      }
      window.addEventListener("board-tv", catalog);
      tellHost(attempt ? "retry" : "ready");
      return () => window.removeEventListener("board-tv", catalog);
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
  }, [attempt]);
  return games.length ? (
    <Home games={games} />
  ) : (
    <div className="status" role="status">
      {status}
      {hosted && <button onClick={() => tellHost("pair")}>连接手机</button>}
      {status !== "正在加载桌游…" && (
        <button autoFocus onClick={() => retry(attempt + 1)}>
          重试
        </button>
      )}
    </div>
  );
}

createRoot(document.getElementById("root")!).render(<App />);
