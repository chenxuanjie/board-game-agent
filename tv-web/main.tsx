import { useEffect, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import "./home.css";

type Game = {
  id: string;
  title: string;
  subtitle: string;
  players: string;
  time: string;
  age: number;
  category: string;
  intro: string;
  summary: string;
  art: string;
};

function Home({ games }: { games: Game[] }) {
  const [index, select] = useState(0);
  const rail = useRef<HTMLDivElement>(null);
  const dialog = useRef<HTMLDialogElement>(null);
  const game = games[index];

  useEffect(() => {
    function navigate(key: string) {
      const modal = dialog.current!;
      const cards = rail.current!.children;
      if (key === "home") {
        modal.close();
        (cards[0] as HTMLButtonElement).focus();
        return;
      }
      if (modal.open) {
        if (key === "back" || key === "select") modal.close();
        if (key === "up" || key === "down") {
          const body = modal.querySelector("p")!;
          body.scrollTop += (key === "up" ? -1 : 1) * body.clientHeight * 0.8;
        }
        return;
      }
      if (key === "select") modal.showModal();
      const offset = key === "right" ? 1 : key === "left" ? -1 : 0;
      if (offset)
        (cards[index + offset] as HTMLButtonElement | undefined)?.focus();
    }
    function move(event: KeyboardEvent) {
      const keys: Record<string, string> = {
        ArrowRight: "right",
        ArrowLeft: "left",
        ArrowDown: "down",
        ArrowUp: "up",
        Home: "home",
        Enter: "select",
        Backspace: "back",
        GoBack: "back",
        Escape: "back",
      };
      const key = keys[event.key];
      if (!key || (key === "back" && !dialog.current!.open)) return;
      event.preventDefault();
      if (event.repeat && (key === "select" || key === "back")) return;
      navigate(key);
    }
    // The host forwards only authenticated TV LAN v1 actions to this page.
    function remote(event: Event) {
      const action = (event as CustomEvent).detail;
      if (action?.method === "tv.key") navigate(action.params?.key);
      if (action?.method === "tv.open" && action.params?.target === "detail") {
        const target = games.findIndex(
          (item) => item.id === action.params.gameId,
        );
        if (target < 0) return;
        dialog.current!.close();
        (rail.current!.children[target] as HTMLButtonElement).click();
      }
    }
    window.addEventListener("keydown", move);
    window.addEventListener("board-tv", remote);
    return () => {
      window.removeEventListener("keydown", move);
      window.removeEventListener("board-tv", remote);
    };
  }, [games, index]);

  return (
    <main>
      <div
        className="hero"
        style={{ backgroundImage: "url(" + game.art + ")" }}
      />
      <header>
        <svg viewBox="0 0 40 40" aria-hidden="true">
          <rect width="34" height="34" x="3" y="3" rx="8" fill="#ffce77" />
          {[12, 28].flatMap((x) =>
            [12, 28].map((y) => (
              <circle key={x + ":" + y} cx={x} cy={y} r="3" />
            )),
          )}
          <circle cx="20" cy="20" r="3" />
        </svg>
        桌游助手<b className="tv">TV</b>
      </header>
      <article aria-live="polite">
        <strong>{game.subtitle}</strong>
        <h1>{game.title}</h1>
        <div className="meta">
          {game.players}
          <i />
          {game.time}
          <i />
          {game.age} 岁以上
        </div>
        <p>{game.intro}</p>
      </article>
      <section>
        <h2>
          精选桌游{" "}
          <small>
            {index + 1} / {games.length}
          </small>
        </h2>
        <div className="rail" ref={rail}>
          {games.map((item, i) => (
            <button
              key={item.id}
              autoFocus={i === 0}
              aria-current={index === i}
              onFocus={(e) => {
                select(i);
                e.currentTarget.scrollIntoView({
                  block: "nearest",
                  inline: "nearest",
                });
              }}
              onClick={(e) => {
                e.currentTarget.focus();
                dialog.current!.showModal();
              }}
            >
              <img src={item.art} alt="" />
              <span>{item.title}</span>
            </button>
          ))}
        </div>
        <footer>
          <kbd>←</kbd>
          <kbd>→</kbd> 切换桌游 <kbd>OK</kbd> 查看详情
        </footer>
      </section>
      <dialog ref={dialog} aria-label="桌游详情">
        <strong>{game.category}</strong>
        <h2>{game.title}</h2>
        <p>{game.summary}</p>
        <button onClick={() => dialog.current!.close()}>返回</button>
      </dialog>
    </main>
  );
}

function App() {
  const [games, setGames] = useState<Game[]>([]);
  const [status, setStatus] = useState("正在加载桌游…");
  const [attempt, retry] = useState(0);
  useEffect(() => {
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
      {status !== "正在加载桌游…" && (
        <button autoFocus onClick={() => retry(attempt + 1)}>
          重试
        </button>
      )}
    </div>
  );
}

createRoot(document.getElementById("root")!).render(<App />);
