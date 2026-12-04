// Opens every demo chat and page of the Windows UI against a real engine and fails on any page error,
// console error or crash screen. Build the UI first (npm run build -w ui).
//
//   node scripts/ui-smoke.mjs [--shots <dir>]      screenshots of each screen go into <dir>
//
// Uses the same demo data folder as the contract tests and the Mac app's screenshots.
import { spawn, execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { createRequire } from "node:module";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const shotsAt = process.argv.indexOf("--shots");
const shots = shotsAt > 0 ? resolve(process.argv[shotsAt + 1]) : null;
if (!existsSync(join(root, "ui/dist/index.html"))) throw new Error("Build the UI first: npm run build -w ui");

let chromium;
try {
  ({ chromium } = createRequire(join(root, "package.json"))("playwright"));
} catch {
  ({ chromium } = await import("playwright"));
}

const home = mkdtempSync(join(tmpdir(), "syph-smoke-"));
const tsx = join(root, "node_modules/tsx/dist/cli.mjs");
execFileSync(process.execPath, [tsx, join(root, "server/src/cli.ts"), "demo-home", home], { stdio: "inherit" });
const port = 7400 + Math.floor(Math.random() * 400);
const server = spawn(process.execPath, [tsx, join(root, "server/src/cli.ts"), "serve", "--home", home, "--port", String(port)], { cwd: root, stdio: ["ignore", "pipe", "pipe"] });
let log = "";
server.stdout.on("data", (d) => (log += d));
server.stderr.on("data", (d) => (log += d));
const base = `http://127.0.0.1:${port}`;

async function waitUp() {
  for (let i = 0; i < 120; i++) {
    try {
      if ((await fetch(`${base}/api/state`)).ok) return;
    } catch {}
    await new Promise((r) => setTimeout(r, 250));
  }
  throw new Error(`The engine didn't start:\n${log}`);
}

const screens = [
  ["chat-new", "#/chat"],
  ["chat", "#/chat/c_demo_hello"],
  ["chat-question", "#/chat/c_demo_question"],
  ["chat-credit", "#/chat/c_demo_credit"],
  ["coordinator", "#/chat/c_demo_coord"],
  ["thread", "#/chat/c_demo_thread_page"],
  ["projects", "#/projects"],
  ["project", "#/projects/p_demo_site"],
  ["tasks", "#/tasks"],
  ["evolve", "#/evolve"],
  ["skills", "#/skills"],
  ["connectors", "#/connectors"],
  ["settings", "#/settings"],
  ["phone", "#/phone"],
];

const failures = [];
let browser;
try {
  await waitUp();
  browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1280, height: 820 } });
  let current = "";
  page.on("pageerror", (e) => failures.push(`${current}: page error: ${e.message}`));
  page.on("console", (m) => {
    // Fonts load from Google; a blocked network must not fail the smoke test.
    if (m.type() === "error" && !/fonts\.(googleapis|gstatic)|Failed to load resource/.test(m.text())) failures.push(`${current}: console error: ${m.text()}`);
  });
  if (shots) mkdirSync(shots, { recursive: true });
  for (const [name, hash] of screens) {
    current = name;
    await page.goto(`${base}/${hash}`, { waitUntil: "networkidle" }).catch(() => {});
    await page.waitForTimeout(700);
    const crashed = await page.getByText(/Something in Syph's window broke|This reply failed to load/).count();
    if (crashed) failures.push(`${name}: the crash screen is showing`);
    if (shots) await page.screenshot({ path: join(shots, `${name}.png`) });
    console.log(`${crashed ? "✗" : "✓"} ${name}`);
  }
} finally {
  await browser?.close();
  server.kill();
}

if (failures.length) {
  console.error(`\n${failures.length} problem${failures.length === 1 ? "" : "s"}:\n${failures.join("\n")}`);
  process.exit(1);
}
console.log("\nEvery screen opened without errors.");
