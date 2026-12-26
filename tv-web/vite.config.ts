import { defineConfig } from "vite";
import { readFile, readdir } from "node:fs/promises";
import { resolve } from "node:path";
import { parse } from "yaml";

// Local preview only. Never serve the library tree, source PDFs or raw metadata.
const games = resolve(
  import.meta.dirname,
  "../../apps/board_game_library/games",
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

export default defineConfig({
  base: "/tv/",
  plugins: [
    {
      name: "local-tv-preview",
      apply: "serve",
      configureServer(server) {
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
});
