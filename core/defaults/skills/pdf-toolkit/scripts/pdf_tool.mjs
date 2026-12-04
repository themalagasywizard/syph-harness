#!/usr/bin/env node
// Zero-dependency PDF inspector & text extractor, with optional pypdf delegation for lossless slice/merge.
import { inflateSync } from "node:zlib";
import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";

function decodePdfLiteral(s) {
  let out = "";
  for (let i = 0; i < s.length; i++) {
    if (s[i] !== "\\") { out += s[i]; continue; }
    const n = s[++i];
    if (n === "n") out += "\n";
    else if (n === "r") out += "\r";
    else if (n === "t") out += "\t";
    else if (/[0-7]/.test(n)) {
      let oct = n;
      for (let k = 0; k < 2 && /[0-7]/.test(s[i + 1] ?? ""); k++) oct += s[++i];
      out += String.fromCharCode(parseInt(oct, 8));
    } else out += n ?? "";
  }
  return out;
}

function decodeHexToken(hex) {
  const clean = hex.replace(/\s+/g, "");
  const padded = clean.length % 2 ? clean + "0" : clean;
  const buf = Buffer.from(padded, "hex");
  if (buf.length >= 2 && buf[0] === 0xfe && buf[1] === 0xff) {
    let out = "";
    for (let i = 2; i + 1 < buf.length; i += 2) out += String.fromCharCode((buf[i] << 8) | buf[i + 1]);
    return out;
  }
  return buf.toString("latin1");
}

function extractStreamStrings(content) {
  const chunks = [];
  for (const bt of content.matchAll(/\bBT\b([\s\S]*?)\bET\b/g)) {
    const block = bt[1];
    const lines = [];
    let cur = "";
    const tokenRe = /\((?:\\.|[^\\()])*\)\s*Tj|<([0-9A-Fa-f\s]+)>\s*Tj|\[([\s\S]*?)\]\s*TJ|\b(T\*|TD|Td)\b/g;
    let m;
    while ((m = tokenRe.exec(block)) !== null) {
      if (m[3]) {
        if (cur.trim()) { lines.push(cur.trim()); cur = ""; }
      } else if (m[1] !== undefined) {
        cur += decodeHexToken(m[1]);
      } else if (m[2] !== undefined) {
        const arr = m[2];
        for (const sub of arr.matchAll(/\((?:\\.|[^\\()])*\)|<([0-9A-Fa-f\s]+)>|(-?\d+(?:\.\d+)?)/g)) {
          if (sub[1] !== undefined) cur += decodeHexToken(sub[1]);
          else if (sub[2] !== undefined) { if (Number(sub[2]) < -120) cur += " "; }
          else cur += decodePdfLiteral(sub[0].slice(1, -1));
        }
      } else {
        const lit = /^\(([\s\S]*)\)\s*Tj$/.exec(m[0]);
        if (lit) cur += decodePdfLiteral(lit[1]);
      }
    }
    if (cur.trim()) lines.push(cur.trim());
    if (lines.length) chunks.push(lines.join("\n"));
  }
  return chunks.join("\n");
}

function getStreams(buf) {
  const raw = buf.toString("latin1");
  const streams = [];
  let pos = 0;
  while (true) {
    const sIdx = raw.indexOf("stream", pos);
    if (sIdx < 0) break;
    const dictStart = Math.max(0, raw.lastIndexOf("<<", sIdx));
    const dict = raw.slice(dictStart, sIdx);
    let dataStart = sIdx + 6;
    if (raw[dataStart] === "\r" && raw[dataStart + 1] === "\n") dataStart += 2;
    else if (raw[dataStart] === "\n" || raw[dataStart] === "\r") dataStart += 1;
    const eIdx = raw.indexOf("endstream", dataStart);
    if (eIdx < 0) break;
    let dataEnd = eIdx;
    if (raw[dataEnd - 2] === "\r" && raw[dataEnd - 1] === "\n") dataEnd -= 2;
    else if (raw[dataEnd - 1] === "\n" || raw[dataEnd - 1] === "\r") dataEnd -= 1;
    const slice = buf.subarray(dataStart, dataEnd);
    if (/\/FlateDecode\b/.test(dict)) {
      try { streams.push(inflateSync(slice).toString("latin1")); } catch { /* skip non-standard filter params */ }
    } else if (!/\/DCTDecode|\/JPXDecode|\/CCITTFaxDecode/.test(dict)) {
      streams.push(slice.toString("latin1"));
    }
    pos = eIdx + 9;
  }
  return streams;
}

function pdfInfo(pdfPath) {
  const buf = readFileSync(pdfPath);
  const raw = buf.toString("latin1");
  const ver = /^%PDF-(\d+\.\d+)/.exec(raw)?.[1] ?? "unknown";
  const pageMatches = raw.match(/\/Type\s*\/Page\b(?!s)/g) || [];
  const counts = [...raw.matchAll(/\/Type\s*\/Pages\b[\s\S]{0,300}?\/Count\s+(\d+)/g)].map((m) => Number(m[1]));
  const pages = pageMatches.length || (counts.length ? Math.max(...counts) : 0);
  const metaField = (k) => {
    const m = new RegExp(`\\/${k}\\s*\\(([^)]*)\\)`).exec(raw);
    return m ? decodePdfLiteral(m[1]) : null;
  };
  const fields = [...new Set([...raw.matchAll(/\/T\s*\(([^)]+)\)/g)].map((m) => decodePdfLiteral(m[1])))];
  console.log(`File:       ${resolve(pdfPath)} (${buf.length.toLocaleString()} bytes)`);
  console.log(`PDF:        v${ver}`);
  console.log(`Pages:      ${pages}`);
  if (metaField("Title")) console.log(`Title:      ${metaField("Title")}`);
  if (metaField("Author")) console.log(`Author:     ${metaField("Author")}`);
  console.log(`Form fields (${fields.length}): ${fields.length ? fields.slice(0, 30).join(", ") : "none"}`);
}

function extractText(pdfPath, outPath) {
  const buf = readFileSync(pdfPath);
  const streams = getStreams(buf);
  const text = streams.map(extractStreamStrings).filter(Boolean).join("\n\n").replace(/[ \t]+/g, " ").trim();
  if (outPath) {
    const abs = resolve(outPath);
    mkdirSync(dirname(abs), { recursive: true });
    writeFileSync(abs, text + "\n", "utf8");
    console.log(`OK: Extracted ${text.length.toLocaleString()} character(s) -> ${abs}`);
  } else {
    console.log(text || "(0 characters extracted — PDF may be scanned images or use custom embedded font glyph maps)");
  }
}

function runPythonPdf(pyCode, args) {
  for (const bin of ["python", "python3"]) {
    try {
      const out = execFileSync(bin, ["-B", "-c", pyCode, ...args], { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
      if (out.trim()) console.log(out.trim());
      return;
    } catch { /* try next */ }
  }
  console.error("ERROR: Page slice/merge requires Python 3 with `pypdf` installed (`pip install pypdf`).");
  process.exit(2);
}

const [, , cmd, ...rest] = process.argv;
if (cmd === "info" && rest[0]) {
  pdfInfo(rest[0]);
} else if (cmd === "extract-text" && rest[0]) {
  const outIdx = rest.indexOf("--out");
  extractText(rest[0], outIdx >= 0 ? rest[outIdx + 1] : undefined);
} else if (cmd === "slice" && rest.length >= 3) {
  const py = `
import sys
from pypdf import PdfReader, PdfWriter
r, spec, out = PdfReader(sys.argv[1]), sys.argv[2], sys.argv[3]
w = PdfWriter()
for part in spec.split(","):
    if "-" in part:
        a, b = map(int, part.split("-", 1))
        for p in range(a - 1, min(b, len(r.pages))): w.add_page(r.pages[p])
    else:
        w.add_page(r.pages[int(part) - 1])
with open(out, "wb") as f: w.write(f)
print(f"OK: Wrote {len(w.pages)} page(s) -> {out}")
`;
  runPythonPdf(py, [resolve(rest[0]), rest[1], resolve(rest[2])]);
} else if (cmd === "merge" && rest.length >= 3) {
  const py = `
import sys
from pypdf import PdfReader, PdfWriter
out, inputs = sys.argv[1], sys.argv[2:]
w = PdfWriter()
for p in inputs:
    for page in PdfReader(p).pages: w.add_page(page)
with open(out, "wb") as f: w.write(f)
print(f"OK: Merged {len(inputs)} files ({len(w.pages)} total pages) -> {out}")
`;
  runPythonPdf(py, rest.map((p) => resolve(p)));
} else {
  console.error("Usage:\n  node pdf_tool.mjs info <input.pdf>\n  node pdf_tool.mjs extract-text <input.pdf> [--out out.txt]\n  node pdf_tool.mjs slice <input.pdf> <1-3,5> <output.pdf>\n  node pdf_tool.mjs merge <output.pdf> <in1.pdf> <in2.pdf> [...]");
  process.exit(1);
}
