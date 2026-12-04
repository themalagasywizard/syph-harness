// Bundles the engine for the Mac app. The Xcode build copies the result into
// Syph.app/Contents/Resources/Engine, and the app starts it from there (EngineHost.swift).
//
//   node scripts/build-engine-mac.mjs [--out <dir>] [--node universal|arm64|x64|none]
//
//   <out>/server.mjs    the engine in one file (no node_modules needed)
//   <out>/defaults/     first-run contents of the data folder
//   <out>/ui/           the web UI (served for the Interface previews), when it has been built
//   <out>/node          Node.js for macOS, the same version as the Node running this script.
//                       Downloaded from nodejs.org and checked against its published SHA-256.
//                       "universal" joins the Apple silicon and Intel builds with lipo (macOS only).
//                       "none" leaves it out: the app then uses the node on the login PATH.
//
// Default out: apple/macOS/build/Engine. Default node: universal on macOS, none elsewhere.
import { build } from "esbuild";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { chmodSync, cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const arg = (name, fallback) => {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : fallback;
};
const out = resolve(arg("out", join(root, "apple/macOS/build/Engine")));
const nodeArch = arg("node", process.platform === "darwin" ? "universal" : "none");
if (!["universal", "arm64", "x64", "none"].includes(nodeArch)) throw new Error(`--node must be universal, arm64, x64 or none (got ${nodeArch})`);
if (nodeArch === "universal" && process.platform !== "darwin") throw new Error("--node universal needs lipo, so it runs on macOS only. Use arm64, x64 or none.");

// Keep a Node binary from an earlier build when it is the one wanted, so rebuilding the engine is quick.
const version = process.versions.node;
let kept = null;
try {
  const prev = JSON.parse(readFileSync(join(out, "engine.json"), "utf8"));
  if (nodeArch !== "none" && prev.node === version && prev.arch === nodeArch && existsSync(join(out, "node"))) {
    kept = join(mkdtempSync(join(tmpdir(), "syph-keep-")), "node");
    renameSync(join(out, "node"), kept);
  }
} catch {
  /* no earlier build */
}
rmSync(out, { recursive: true, force: true });
mkdirSync(out, { recursive: true });

await build({
  entryPoints: [join(root, "server/src/cli.ts")],
  outfile: join(out, "server.mjs"),
  bundle: true,
  platform: "node",
  format: "esm",
  target: "node22",
  external: ["esbuild"],
  banner: { js: 'import { createRequire as __syphRequire } from "node:module"; const require = __syphRequire(import.meta.url);' },
  legalComments: "none",
  logLevel: "warning",
});
cpSync(join(root, "core/defaults"), join(out, "defaults"), { recursive: true });
if (existsSync(join(root, "ui/dist/index.html"))) cpSync(join(root, "ui/dist"), join(out, "ui"), { recursive: true });

async function download(url) {
  const res = await fetch(url);
  if (!res.ok) throw new Error(`Couldn't download ${url}: ${res.status}`);
  return Buffer.from(await res.arrayBuffer());
}

/** The node binary for one architecture, checked against nodejs.org's SHASUMS256.txt. */
async function nodeFor(arch, sums, work) {
  const name = `node-v${version}-darwin-${arch}.tar.gz`;
  const tgz = await download(`https://nodejs.org/dist/v${version}/${name}`);
  const want = sums.split("\n").find((l) => l.endsWith(`  ${name}`))?.split(/\s+/)[0];
  const got = createHash("sha256").update(tgz).digest("hex");
  if (!want || want !== got) throw new Error(`${name}: checksum mismatch (want ${want}, got ${got})`);
  const file = join(work, name);
  writeFileSync(file, tgz);
  const dir = join(work, arch);
  mkdirSync(dir);
  execFileSync("tar", ["-xzf", file, "-C", dir, "--strip-components=2", `node-v${version}-darwin-${arch}/bin/node`]);
  return join(dir, "node");
}

if (kept) {
  renameSync(kept, join(out, "node"));
} else if (nodeArch !== "none") {
  const work = mkdtempSync(join(tmpdir(), "syph-node-"));
  const sums = (await download(`https://nodejs.org/dist/v${version}/SHASUMS256.txt`)).toString("utf8");
  const target = join(out, "node");
  if (nodeArch === "universal") {
    const [arm, x64] = [await nodeFor("arm64", sums, work), await nodeFor("x64", sums, work)];
    execFileSync("lipo", ["-create", arm, x64, "-output", target]);
  } else {
    cpSync(await nodeFor(nodeArch, sums, work), target);
  }
  chmodSync(target, 0o755);
  rmSync(work, { recursive: true, force: true });
}

writeFileSync(join(out, "engine.json"), JSON.stringify({ node: nodeArch === "none" ? null : version, arch: nodeArch, builtAt: new Date().toISOString(), commit: (() => { try { return execFileSync("git", ["rev-parse", "--short", "HEAD"], { cwd: root }).toString().trim(); } catch { return null; } })() }, null, 2));
console.log(`Engine for the Mac app written to ${out} (node: ${nodeArch === "none" ? "from the login PATH" : `v${version} ${nodeArch}`})`);
