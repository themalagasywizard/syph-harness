// Prints contracts/features.yml as a Markdown table (CI adds it to each run's summary).
// The file is a flat YAML list: `- id:` starts a feature, then `key: value` lines.
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
export function readFeatures(text = readFileSync(resolve(root, "contracts/features.yml"), "utf8")) {
  const out = [];
  for (const raw of text.split("\n")) {
    const line = raw.replace(/\s+#.*$/, "");
    if (!line.trim() || line.trim().startsWith("#")) continue;
    const m = /^(\s*)(- )?([\w-]+):\s*(.*)$/.exec(line);
    if (!m) throw new Error(`features.yml: can't read "${raw}"`);
    if (m[2]) out.push({});
    if (!out.length) throw new Error("features.yml: a feature starts with `- id:`");
    out[out.length - 1][m[3]] = m[4].replace(/^"(.*)"$/, "$1");
  }
  return out;
}

const STATES = new Set(["done", "partial", "planned", "n/a"]);
const icon = { done: "✅", partial: "🟡", planned: "⬜", "n/a": "–" };
if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const features = readFeatures();
  const bad = features.flatMap((f) => ["windows", "mac", "ios"].filter((k) => !STATES.has(f[k])).map((k) => `${f.id}: ${k} is "${f[k]}"`));
  if (bad.length) {
    console.error(`features.yml: each app needs done, partial, planned or n/a:\n${bad.join("\n")}`);
    process.exit(1);
  }
  console.log("### Feature parity\n\n| Feature | Windows | Mac | iPhone |\n| --- | :-: | :-: | :-: |");
  for (const f of features) console.log(`| ${f.name} | ${icon[f.windows]} | ${icon[f.mac]} | ${icon[f.ios]} |`);
}
