// Writes the design tokens from contracts/tokens/tokens.json into each app:
//   ui/src/tokens.css                                    (Windows app)
//   apple/SyphKit/Sources/SyphKit/Design/Tokens.swift    (Mac and iPhone apps)
// `--check` fails when either file differs from what this script would write (CI runs it).
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const tokens = JSON.parse(readFileSync(resolve(root, "contracts/tokens/tokens.json"), "utf8"));
const HEADER = "Generated from contracts/tokens/tokens.json by scripts/gen-tokens.mjs. Do not edit by hand.";

const rgb = (hex) => {
  const v = parseInt(hex.replace("#", ""), 16);
  return [(v >> 16) & 255, (v >> 8) & 255, v & 255];
};
const cssColor = (t, scheme) => {
  const hex = t[scheme];
  const a = t.alpha?.[scheme];
  return a === undefined ? hex : `rgba(${rgb(hex).join(", ")}, ${a.toFixed(2)})`;
};

function css() {
  const colors = Object.entries(tokens.color);
  const dark = colors.map(([k, t]) => `  --${k}: ${cssColor(t, "dark")};`);
  const light = colors.map(([k, t]) => `  --${k}: ${cssColor(t, "light")};`);
  return `/* ${HEADER} */
/* Restrained, near-monochrome palette. One cool accent, used sparingly. No gradients. */
:root {
${dark.join("\n")}
  --radius: ${tokens.radius.base}px;
  --sidebar-w: ${tokens.size.sidebar}px;
  --font: ${tokens.font.sans.css};
  --serif: ${tokens.font.serif.css};
  --mono: ${tokens.font.mono.css};
  color-scheme: dark;
}

:root[data-theme="light"] {
${light.join("\n")}
  color-scheme: light;
}
`;
}

const camel = (k) => k.replace(/-(\w)/g, (_, c) => c.toUpperCase());
const swiftColor = (t) => {
  const a = t.alpha ?? {};
  return `TokenColor(dark: "${t.dark}", light: "${t.light}", darkAlpha: ${(a.dark ?? 1).toFixed(2)}, lightAlpha: ${(a.light ?? 1).toFixed(2)})`;
};

function swift() {
  const lines = Object.entries(tokens.color).map(([k, t]) => `        static let ${camel(k)} = ${swiftColor(t)}`);
  const phone = Object.entries(tokens.phone.color).map(([k, t]) => `        static let ${camel(k)} = ${swiftColor(t)}`);
  return `// ${HEADER}

/// One colour in both themes, as hex, with an opacity for each.
struct TokenColor: Hashable, Sendable {
    var dark: String
    var light: String
    var darkAlpha: Double = 1
    var lightAlpha: Double = 1
}

/// Syph's design tokens, shared with the Windows app.
enum Tokens {
    static let version = ${tokens.version}

    enum Color {
${lines.join("\n")}
    }

    /// Higher-contrast text colours the iPhone uses for small print.
    enum Phone {
${phone.join("\n")}
    }

    static let radius: Double = ${tokens.radius.base}
    static let sidebarWidth: Double = ${tokens.size.sidebar}
    static let titlebarHeight: Double = ${tokens.size.titlebar}
    static let textSize: Double = ${tokens.text.base}
    static let codeSize: Double = ${tokens.text.code}

    enum Font {
        static let sans = "${tokens.font.sans.postscript}"
        static let sansFamily = "${tokens.font.sans.family}"
        static let serif = "${tokens.font.serif.postscript}"
        static let mono = "${tokens.font.mono.postscript}"
        static let monoFamily = "${tokens.font.mono.family}"
    }
}
`;
}

const outputs = [
  [resolve(root, "ui/src/tokens.css"), css()],
  [resolve(root, "apple/SyphKit/Sources/SyphKit/Design/Tokens.swift"), swift()],
];

if (process.argv.includes("--check")) {
  const stale = outputs.filter(([file, text]) => !existsSync(file) || readFileSync(file, "utf8") !== text);
  for (const [file] of stale) console.error(`${file.slice(root.length + 1)} is out of date. Run: node scripts/gen-tokens.mjs`);
  if (stale.length) process.exit(1);
  console.log("Design tokens are up to date.");
} else {
  for (const [file, text] of outputs) writeFileSync(file, text);
  console.log("Wrote ui/src/tokens.css and SyphKit Tokens.swift.");
}
