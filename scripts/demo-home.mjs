// Writes a Syph data folder with demo projects, chats, threads, tasks and proposals (server/src/demo-home.ts).
//   node scripts/demo-home.mjs <dir>
// Start an engine on it with: npm run syph -- serve --home <dir>
import { execFileSync } from "node:child_process";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const dir = process.argv[2];
if (!dir) {
  console.error("Usage: node scripts/demo-home.mjs <dir>");
  process.exit(1);
}
execFileSync(process.execPath, [join(root, "node_modules/tsx/dist/cli.mjs"), join(root, "server/src/cli.ts"), "demo-home", resolve(dir)], { stdio: "inherit" });
