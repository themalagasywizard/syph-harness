// Checks that a pull request stays in one lane (see AGENTS.md and .github/lanes.json).
//
//   node scripts/check-lanes.mjs <base-ref>           compare HEAD with a base (e.g. origin/main)
//   node scripts/check-lanes.mjs --files a b c         check a list of paths
//   CROSS_LANE=1 node scripts/check-lanes.mjs …       allowed to span lanes (the `cross-lane` label)
//
// A PR may touch `contracts/` together with one other lane (contract first). Anything wider needs
// the `cross-lane` label. Generated files count as `contracts`, because they come from contracts/.
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const config = JSON.parse(readFileSync(resolve(root, ".github/lanes.json"), "utf8"));

/** The lane a path belongs to, or null for files any PR may touch. */
export function laneOf(file) {
  if (config.free.includes(file)) return null;
  if (config.generated.includes(file)) return "contracts";
  for (const lane of config.lanes) {
    if (lane.perFolder && file.startsWith(lane.perFolder)) {
      const folder = file.slice(lane.perFolder.length).split("/")[0];
      return `mac-${folder.toLowerCase()}`;
    }
    for (const p of lane.paths ?? []) {
      if (p === "" ? !file.includes("/") : file.startsWith(p)) return lane.id;
    }
  }
  return "repo";
}

export function checkLanes(files, crossLane = false) {
  const byLane = new Map();
  for (const f of files) {
    const lane = laneOf(f);
    if (!lane) continue;
    if (!byLane.has(lane)) byLane.set(lane, []);
    byLane.get(lane).push(f);
  }
  const lanes = [...byLane.keys()];
  const others = lanes.filter((l) => l !== "contracts");
  const ok = crossLane || others.length <= 1;
  return { ok, lanes, byLane };
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const args = process.argv.slice(2);
  let files;
  if (args[0] === "--files") files = args.slice(1);
  else {
    const base = args[0] ?? "origin/main";
    files = execFileSync("git", ["diff", "--name-only", `${base}...HEAD`], { cwd: root, encoding: "utf8" }).split("\n").filter(Boolean);
  }
  const cross = process.env.CROSS_LANE === "1";
  const { ok, lanes, byLane } = checkLanes(files, cross);
  for (const [lane, list] of byLane) console.log(`${lane}: ${list.length} file${list.length === 1 ? "" : "s"}`);
  if (!lanes.length) console.log("Only shared files changed.");
  if (!ok) {
    console.error(`\nThis PR touches ${lanes.filter((l) => l !== "contracts").length} lanes (${lanes.join(", ")}).`);
    console.error("Split it into one PR per lane (contract changes go first), or add the `cross-lane` label if it really has to land together. See AGENTS.md.");
    process.exit(1);
  }
  console.log(cross && lanes.length > 1 ? "\nSpans several lanes, allowed by the cross-lane label." : "\nLanes OK.");
}
