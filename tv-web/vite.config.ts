import { defineConfig } from "vite";
import { readFile, readdir } from "node:fs/promises";
import { resolve } from "node:path";
import { parse } from "yaml";

// Local preview only. Never serve the library tree, source PDFs or raw metadata.
const games = resolve(
  import.meta.dirname,
  "../../apps/board_game_library/games",
);
const notoFont = resolve(
  import.meta.dirname,
  "../assets/fonts/NotoSansSC-Variable.ttf",
);

async function preview() {
  const rows = [];
  for (const id of (await readdir(games)).sort()) {
    if (!/^[a-z0-9-]+$/.test(id)) continue;
    const { display } = parse(
      await readFile(resolve(games, id, "game.yaml"), "utf8"),
    );
    if (!display?.enabled) continue;
    const zh = display.locales.zhHans;
    const image = await readFile(resolve(games, id, "media/hero.webp"));
    rows.push({
      id,
      title: zh.title,
      subtitle: zh.subtitle,
      players: zh.player_count,
      supported: display.supported_players,
      time: zh.play_time,
      age: display.minimum_age,
      category: zh.category_line,
      intro: zh.hero_tagline,
      summary: zh.summary,
      art: "data:image/webp;base64," + image.toString("base64"),
    });
  }
  return rows;
}

function fontFaceStyle(url: string) {
  return `<style>@font-face{font-family:"Noto Sans SC";src:url("${url}") format("truetype");font-weight:100 900;font-style:normal;font-display:swap;}</style>`;
}

export default defineConfig(({ command, mode }) => {
  const fontUrl =
    command === "serve"
      ? "./fonts/NotoSansSC-Variable.ttf"
      : mode === "android"
        ? "../flutter_assets/assets/fonts/NotoSansSC-Variable.ttf"
        : "../assets/assets/fonts/NotoSansSC-Variable.ttf";

  return {
    base: "/tv/",
    build: {
      // Projectors may ship with a vendor WebView that predates ?. and ??.
      target: mode === "android" ? "chrome60" : "chrome96",
      modulePreload: false,
      outDir: mode === "android" ? "dist" : "../build/web/tv",
    },
    plugins: [
      {
        name: "bundled-noto-font",
        transformIndexHtml(html) {
          return html.replace("</head>", `  ${fontFaceStyle(fontUrl)}\n  </head>`);
        },
      },
      {
        name: "android-asset-scripts",
        apply: (_, env) => env.mode === "android",
        // Classic scripts avoid module CORS restrictions on android_asset URLs.
        transformIndexHtml(html) {
          return html
            .replace('type="module"', "defer")
            .replace("<head>", `<head>
    <script>
      (function () {
        var version = /Chrome\\/(\\d+)/.exec(navigator.userAgent);
        function report(stage) {
          if (window.BoardTv) window.BoardTv.postMessage(JSON.stringify({
            type: "boot", stage: stage, version: version ? version[1] : ""
          }));
        }
        report("html");
        window.addEventListener("error", function (event) {
          if (event.target && event.target.tagName === "SCRIPT") report("script");
          else if (event.message) report("javascript");
        }, true);
      })();
    </script>`)
            .replaceAll(" crossorigin", "");
        },
      },
      {
        name: "local-tv-snapshot",
        apply: (_, env) =>
          env.command === "build" && env.mode === "local-preview",
        async generateBundle() {
          const rows = await preview();
          if (!rows.length) this.error("No games available for TV preview");
          this.emitFile({
            type: "asset",
            fileName: "preview.json",
            source: JSON.stringify(rows),
          });
        },
      },
      {
        name: "local-tv-preview",
        apply: "serve",
        configureServer(server) {
          server.middlewares.use("/tv/fonts/NotoSansSC-Variable.ttf", async (_req, res) => {
            try {
              const data = await readFile(notoFont);
              res.setHeader("Content-Type", "font/ttf");
              res.setHeader("Cache-Control", "public, max-age=3600");
              res.end(data);
            } catch (error) {
              console.error(error);
              res.writeHead(404).end();
            }
          });
          server.middlewares.use("/tv/preview.json", async (_req, res) => {
            try {
              const data = await preview();
              res.setHeader("Content-Type", "application/json");
              res.end(JSON.stringify(data));
            } catch (error) {
              console.error(error);
              res.writeHead(503).end();
            }
          });
        },
      },
    ],
  };
});
