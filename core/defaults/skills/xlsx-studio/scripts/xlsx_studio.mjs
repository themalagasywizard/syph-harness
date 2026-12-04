#!/usr/bin/env node
// Zero-dependency OOXML .xlsx builder & formula auditor for Syph.
import { deflateRawSync, inflateRawSync } from "node:zlib";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";

const THEMES = {
  navy: { headerFill: "0F1E36", headerText: "FFFFFF", totalFill: "EEF2F8", sectionFill: "E2E8F0", zebraFill: "F8FAFC", border: "CBD5E1" },
  emerald: { headerFill: "064E3B", headerText: "FFFFFF", totalFill: "ECFDF5", sectionFill: "D1FAE5", zebraFill: "F8FAF9", border: "CBD5E1" },
  slate: { headerFill: "1E293B", headerText: "FFFFFF", totalFill: "F1F5F9", sectionFill: "E2E8F0", zebraFill: "F8FAFC", border: "CBD5E1" },
};

const NUM_FMTS = [
  { id: 0, code: "General", key: "general" },
  { id: 1, code: "#,##0", key: "integer" },
  { id: 2, code: "#,##0.00", key: "decimal" },
  { id: 164, code: "$#,##0;($#,##0);\"-\"", key: "currency" },
  { id: 165, code: "$#,##0.00;($#,##0.00);\"-\"", key: "currency_cents" },
  { id: 10, code: "0.0%", key: "percent" },
  { id: 166, code: "0.0\"x\"", key: "multiplier" },
  { id: 14, code: "yyyy-mm-dd", key: "date" },
];

const ERR_TOKENS = new Set(["#DIV/0!", "#REF!", "#VALUE!", "#NAME?", "#N/A", "#NUM!"]);

// ---------- Minimal ZIP read/write ----------
const CRC_TABLE = (() => {
  const t = new Uint32Array(256);
  for (let i = 0; i < 256; i++) {
    let c = i;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[i] = c >>> 0;
  }
  return t;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function writeZip(entries) {
  const locals = [];
  const centrals = [];
  let offset = 0;
  for (const { name, data } of entries) {
    const raw = Buffer.isBuffer(data) ? data : Buffer.from(String(data), "utf8");
    const comp = deflateRawSync(raw);
    const nameBuf = Buffer.from(name, "utf8");
    const crc = crc32(raw);

    const lh = Buffer.alloc(30);
    lh.writeUInt32LE(0x04034b50, 0);
    lh.writeUInt16LE(20, 4);
    lh.writeUInt16LE(0x0800, 6);
    lh.writeUInt16LE(8, 8);
    lh.writeUInt32LE(crc, 14);
    lh.writeUInt32LE(comp.length, 18);
    lh.writeUInt32LE(raw.length, 22);
    lh.writeUInt16LE(nameBuf.length, 26);
    locals.push(lh, nameBuf, comp);

    const ch = Buffer.alloc(46);
    ch.writeUInt32LE(0x02014b50, 0);
    ch.writeUInt16LE(20, 4);
    ch.writeUInt16LE(20, 6);
    ch.writeUInt16LE(0x0800, 8);
    ch.writeUInt16LE(8, 10);
    ch.writeUInt32LE(crc, 16);
    ch.writeUInt32LE(comp.length, 20);
    ch.writeUInt32LE(raw.length, 24);
    ch.writeUInt16LE(nameBuf.length, 28);
    ch.writeUInt32LE(offset, 42);
    centrals.push(ch, nameBuf);

    offset += 30 + nameBuf.length + comp.length;
  }
  const cd = Buffer.concat(centrals);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(entries.length, 8);
  eocd.writeUInt16LE(entries.length, 10);
  eocd.writeUInt32LE(cd.length, 12);
  eocd.writeUInt32LE(offset, 16);
  return Buffer.concat([...locals, cd, eocd]);
}

function readZip(buf) {
  let eocd = -1;
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 65557); i--) {
    if (buf.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
  }
  if (eocd < 0) throw new Error("Not a valid ZIP / XLSX file.");
  const count = buf.readUInt16LE(eocd + 10);
  let p = buf.readUInt32LE(eocd + 16);
  const out = new Map();
  for (let n = 0; n < count && p + 46 <= buf.length; n++) {
    if (buf.readUInt32LE(p) !== 0x02014b50) break;
    const method = buf.readUInt16LE(p + 10);
    const compSize = buf.readUInt32LE(p + 20);
    const nameLen = buf.readUInt16LE(p + 28);
    const extraLen = buf.readUInt16LE(p + 30);
    const commentLen = buf.readUInt16LE(p + 32);
    const local = buf.readUInt32LE(p + 42);
    const name = buf.toString("utf8", p + 46, p + 46 + nameLen);
    p += 46 + nameLen + extraLen + commentLen;
    const lNameLen = buf.readUInt16LE(local + 26);
    const lExtraLen = buf.readUInt16LE(local + 28);
    const start = local + 30 + lNameLen + lExtraLen;
    const slice = buf.subarray(start, start + compSize);
    out.set(name, method === 0 ? Buffer.from(slice) : inflateRawSync(slice));
  }
  return out;
}

const esc = (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

function colName(idx) {
  let n = idx + 1, s = "";
  while (n > 0) {
    const r = (n - 1) % 26;
    s = String.fromCharCode(65 + r) + s;
    n = Math.floor((n - 1) / 26);
  }
  return s;
}

function parseRef(ref) {
  const m = /^\$?([A-Z]+)\$?(\d+)$/i.exec(ref.trim());
  if (!m) return null;
  let col = 0;
  for (const ch of m[1].toUpperCase()) col = col * 26 + (ch.charCodeAt(0) - 64);
  return { c: col - 1, r: Number(m[2]) - 1 };
}

// ---------- Lightweight cached formula evaluator ----------
function splitArgs(str) {
  const out = [];
  let cur = "", depth = 0, inQuote = false;
  for (let i = 0; i < str.length; i++) {
    const ch = str[i];
    if (ch === '"') inQuote = !inQuote;
    if (!inQuote) {
      if (ch === "(") depth++;
      else if (ch === ")") depth--;
      else if (ch === "," && depth === 0) { out.push(cur.trim()); cur = ""; continue; }
    }
    cur += ch;
  }
  if (cur.trim()) out.push(cur.trim());
  return out;
}

function evalFormula(rawExpr, sheetName, book, visiting = new Set()) {
  const key = `${sheetName}!${rawExpr}`;
  if (visiting.has(key)) return "#REF!";
  visiting.add(key);

  const resolveCell = (sName, c, r) => {
    const sh = book.get(sName);
    if (!sh || r < 0 || r >= sh.grid.length || c < 0 || c >= (sh.grid[r]?.length ?? 0)) return "#REF!";
    const cell = sh.grid[r][c];
    if (cell === null || cell === undefined || cell === "") return 0;
    if (typeof cell === "number") return cell;
    if (typeof cell === "boolean") return cell ? 1 : 0;
    if (typeof cell === "string" && cell.startsWith("=")) {
      return evalFormula(cell.slice(1).trim(), sName, book, new Set(visiting));
    }
    const n = Number(cell);
    return Number.isFinite(n) ? n : String(cell);
  };

  const expandRange = (token) => {
    let targetSheet = sheetName;
    let rangePart = token.trim();
    const bang = rangePart.indexOf("!");
    if (bang > 0) {
      targetSheet = rangePart.slice(0, bang).replace(/^'|'$/g, "");
      rangePart = rangePart.slice(bang + 1);
    }
    const [aStr, bStr] = rangePart.split(":");
    const a = parseRef(aStr);
    const b = parseRef(bStr);
    if (!a || !b || !book.has(targetSheet)) return ["#REF!"];
    const vals = [];
    for (let r = Math.min(a.r, b.r); r <= Math.max(a.r, b.r); r++) {
      for (let c = Math.min(a.c, b.c); c <= Math.max(a.c, b.c); c++) {
        vals.push(resolveCell(targetSheet, c, r));
      }
    }
    return vals;
  };

  const evalExpr = (expr) => {
    const e = expr.trim();
    const fnMatch = /^([A-Z0-9_]+)\(([\s\S]*)\)$/i.exec(e);
    if (fnMatch) {
      // Ensure outer parens belong to fnMatch
      let depth = 0, balanced = true;
      const inner = fnMatch[2];
      for (let i = 0; i < inner.length; i++) {
        if (inner[i] === "(") depth++;
        else if (inner[i] === ")") { depth--; if (depth < 0) { balanced = false; break; } }
      }
      if (balanced && depth === 0) {
        const fn = fnMatch[1].toUpperCase();
        const args = splitArgs(inner);
        if (fn === "IFERROR") {
          const v = evalExpr(args[0] ?? "0");
          return typeof v === "string" && ERR_TOKENS.has(v) ? evalExpr(args[1] ?? "0") : v;
        }
        if (fn === "IF") {
          const condStr = args[0] ?? "0";
          const cmp = /^(.*?)(<=|>=|<>|<|>|=)(.*)$/.exec(condStr);
          let ok = false;
          if (cmp) {
            const lv = evalExpr(cmp[1]);
            const rv = evalExpr(cmp[3]);
            if ((typeof lv === "string" && ERR_TOKENS.has(lv)) || (typeof rv === "string" && ERR_TOKENS.has(rv))) return typeof lv === "string" && ERR_TOKENS.has(lv) ? lv : rv;
            const op = cmp[2];
            ok = op === "=" ? lv == rv : op === "<>" ? lv != rv : op === "<" ? lv < rv : op === ">" ? lv > rv : op === "<=" ? lv <= rv : lv >= rv;
          } else {
            ok = Boolean(evalExpr(condStr));
          }
          return evalExpr(ok ? (args[1] ?? "0") : (args[2] ?? "0"));
        }
        const flat = [];
        for (const a of args) {
          if (a.includes(":")) flat.push(...expandRange(a));
          else flat.push(evalExpr(a));
        }
        const err = flat.find((x) => typeof x === "string" && ERR_TOKENS.has(x));
        if (err) return err;
        const nums = flat.filter((x) => typeof x === "number" && Number.isFinite(x));
        if (fn === "SUM") return nums.reduce((s, x) => s + x, 0);
        if (fn === "AVERAGE") return nums.length ? nums.reduce((s, x) => s + x, 0) / nums.length : "#DIV/0!";
        if (fn === "MIN") return nums.length ? Math.min(...nums) : 0;
        if (fn === "MAX") return nums.length ? Math.max(...nums) : 0;
        if (fn === "COUNT") return nums.length;
        if (fn === "ABS") return Math.abs(Number(flat[0]) || 0);
        if (fn === "ROUND") {
          const f = 10 ** (Number(flat[1]) || 0);
          return Math.round((Number(flat[0]) || 0) * f) / f;
        }
        return null; // Unknown Excel function: leave cached <v> omitted, Excel computes on open
      }
    }

    if (/^".*"$/.test(e)) return e.slice(1, -1);

    // Replace innermost function calls iteratively
    let work = e;
    let guard = 0;
    while (/[A-Z0-9_]+\([^()]*\)/i.test(work) && guard++ < 30) {
      let failed = null;
      work = work.replace(/([A-Z0-9_]+)\(([^()]*)\)/gi, (full) => {
        const v = evalExpr(full);
        if (v === null || (typeof v === "string" && ERR_TOKENS.has(v))) { failed = v; return "0"; }
        return typeof v === "string" ? JSON.stringify(v) : String(v);
      });
      if (failed !== null) return failed;
    }

    // Replace cross-sheet and local cell references
    let refErr = null;
    work = work.replace(/(?:'([^']+)'|([A-Za-z0-9_]+))!\$?([A-Z]+)\$?(\d+)|\$?([A-Z]+)\$?(\d+)/gi, (m, qSheet, uSheet, sc, sr, lc, lr) => {
      const sName = qSheet || uSheet || sheetName;
      const ref = parseRef(`${sc || lc}${sr || lr}`);
      if (!ref || !book.has(sName)) { refErr = "#REF!"; return "0"; }
      const v = resolveCell(sName, ref.c, ref.r);
      if (v === null || (typeof v === "string" && ERR_TOKENS.has(v))) { refErr = v; return "0"; }
      return typeof v === "number" ? `(${v})` : "0";
    });
    if (refErr !== null) return refErr;

    if (!/^[0-9+\-*/().\s]+$/.test(work)) return null;
    try {
      const val = Function(`"use strict"; return (${work});`)();
      if (typeof val === "number" && !Number.isFinite(val)) return "#DIV/0!";
      return typeof val === "number" ? val : null;
    } catch {
      return "#VALUE!";
    }
  };

  return evalExpr(rawExpr);
}

// ---------- Build XLSX ----------
function buildWorkbook(specPath, outPath) {
  const spec = JSON.parse(readFileSync(specPath, "utf8"));
  if (!Array.isArray(spec.sheets) || !spec.sheets.length) throw new Error("Spec requires a non-empty `sheets` array.");
  const theme = THEMES[spec.theme] || THEMES.navy;

  const book = new Map();
  for (const sh of spec.sheets) {
    if (!sh.name) throw new Error("Every sheet requires a `name`.");
    const cols = sh.columns || [];
    const headerRow = cols.map((c) => (typeof c === "string" ? c : c.header ?? ""));
    const grid = [headerRow];
    const rowStyles = ["header"];
    for (const r of sh.rows || []) {
      if (Array.isArray(r)) {
        grid.push(r);
        rowStyles.push("normal");
      } else {
        grid.push(r.cells || []);
        rowStyles.push(r.style || "normal");
      }
    }
    book.set(sh.name, { def: sh, cols, grid, rowStyles });
  }

  // Style xfs: 4 row variants (normal, zebra, total, section) * 8 formats * 2 alignments + 2 header alignments
  const xfs = [];
  const xfIndex = new Map();
  for (const rowKind of ["normal", "zebra", "total", "section"]) {
    for (const nf of NUM_FMTS) {
      for (const align of ["left", "right"]) {
        const fontId = rowKind === "total" || rowKind === "section" ? 2 : 0;
        const fillId = rowKind === "zebra" ? 3 : rowKind === "total" ? 4 : rowKind === "section" ? 5 : 0;
        const borderId = rowKind === "total" ? 2 : 1;
        const idx = xfs.length;
        xfs.push(`<xf numFmtId="${nf.id}" fontId="${fontId}" fillId="${fillId}" borderId="${borderId}" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="${align}" vertical="center"/></xf>`);
        xfIndex.set(`${rowKind}:${nf.key}:${align}`, idx);
      }
    }
  }
  const headerLeftIdx = xfs.length;
  xfs.push(`<xf numFmtId="0" fontId="1" fillId="2" borderId="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="left" vertical="center"/></xf>`);
  const headerRightIdx = xfs.length;
  xfs.push(`<xf numFmtId="0" fontId="1" fillId="2" borderId="1" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="right" vertical="center"/></xf>`);

  const sharedStrings = [];
  const sharedMap = new Map();
  const intern = (s) => {
    const str = String(s);
    if (!sharedMap.has(str)) { sharedMap.set(str, sharedStrings.length); sharedStrings.push(str); }
    return sharedMap.get(str);
  };

  const errors = [];
  const warnings = [];
  let totalFormulas = 0;
  const sheetXmls = [];

  let sheetIdx = 0;
  for (const [sName, sh] of book.entries()) {
    sheetIdx++;
    const colCount = Math.max(sh.cols.length, ...sh.grid.map((r) => r.length));
    const colWidths = Array.from({ length: colCount }, (_, ci) => {
      const explicit = typeof sh.cols[ci] === "object" ? sh.cols[ci]?.width : undefined;
      if (explicit) return explicit;
      let maxLen = 10;
      for (const r of sh.grid) maxLen = Math.max(maxLen, String(r[ci] ?? "").length + 4);
      return Math.min(44, maxLen);
    });

    const colsXml = `<cols>${colWidths.map((w, i) => `<col min="${i + 1}" max="${i + 1}" width="${w}" customWidth="1"/>`).join("")}</cols>`;
    const rowsXml = [];

    for (let r = 0; r < sh.grid.length; r++) {
      const row = sh.grid[r];
      const rStyle = sh.rowStyles[r];
      const cellsXml = [];

      // Check hardcoded total warning
      if (rStyle === "total") {
        const numericStatic = row.slice(1).filter((v) => typeof v === "number");
        if (numericStatic.length > 0) {
          warnings.push(`${sName} row ${r + 1} ('total' style) has static numbers instead of =SUM(...) formulas.`);
        }
      }

      for (let c = 0; c < colCount; c++) {
        const ref = `${colName(c)}${r + 1}`;
        const raw = row[c];
        const colDef = typeof sh.cols[c] === "object" ? sh.cols[c] : {};
        const fmtKey = NUM_FMTS.some((f) => f.key === colDef?.format) ? colDef.format : "general";
        const defaultAlign = c === 0 && fmtKey === "general" ? "left" : fmtKey === "general" && typeof raw === "string" && !raw.startsWith("=") ? "left" : "right";
        const align = colDef?.align || defaultAlign;

        if (r === 0) {
          const sIdx = align === "right" ? headerRightIdx : headerLeftIdx;
          const si = intern(raw ?? "");
          cellsXml.push(`<c r="${ref}" s="${sIdx}" t="s"><v>${si}</v></c>`);
          continue;
        }

        const kind = rStyle === "normal" && r % 2 === 0 ? "zebra" : rStyle;
        const sIdx = xfIndex.get(`${kind}:${fmtKey}:${align}`) ?? 0;

        if (raw === null || raw === undefined || raw === "") {
          cellsXml.push(`<c r="${ref}" s="${sIdx}"/>`);
        } else if (typeof raw === "number") {
          cellsXml.push(`<c r="${ref}" s="${sIdx}"><v>${raw}</v></c>`);
        } else if (typeof raw === "boolean") {
          cellsXml.push(`<c r="${ref}" s="${sIdx}" t="b"><v>${raw ? 1 : 0}</v></c>`);
        } else if (typeof raw === "string" && raw.startsWith("=")) {
          totalFormulas++;
          const expr = raw.slice(1).trim();
          const cached = evalFormula(expr, sName, book);
          if (typeof cached === "string" && ERR_TOKENS.has(cached)) {
            errors.push(`${sName}!${ref} (${raw}) -> ${cached}`);
            cellsXml.push(`<c r="${ref}" s="${sIdx}" t="e"><f>${esc(expr)}</f><v>${esc(cached)}</v></c>`);
          } else if (typeof cached === "number" && Number.isFinite(cached)) {
            cellsXml.push(`<c r="${ref}" s="${sIdx}"><f>${esc(expr)}</f><v>${cached}</v></c>`);
          } else if (typeof cached === "string") {
            cellsXml.push(`<c r="${ref}" s="${sIdx}" t="str"><f>${esc(expr)}</f><v>${esc(cached)}</v></c>`);
          } else {
            cellsXml.push(`<c r="${ref}" s="${sIdx}"><f>${esc(expr)}</f></c>`);
          }
        } else if (fmtKey === "date" && /^\d{4}-\d{2}-\d{2}$/.test(String(raw))) {
          const serial = Math.round(Date.parse(`${raw}T00:00:00Z`) / 86400000 + 25569);
          cellsXml.push(`<c r="${ref}" s="${sIdx}"><v>${serial}</v></c>`);
        } else {
          const si = intern(raw);
          cellsXml.push(`<c r="${ref}" s="${sIdx}" t="s"><v>${si}</v></c>`);
        }
      }
      const ht = r === 0 ? ' ht="24" customHeight="1"' : rStyle === "total" ? ' ht="21" customHeight="1"' : "";
      rowsXml.push(`<row r="${r + 1}"${ht}>${cellsXml.join("")}</row>`);
    }

    const freeze = Number(sh.def.freezeRows ?? 1);
    const views = freeze > 0
      ? `<sheetViews><sheetView workbookViewId="0"><pane ySplit="${freeze}" topLeftCell="A${freeze + 1}" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>`
      : `<sheetViews><sheetView workbookViewId="0"/></sheetViews>`;

    sheetXmls.push({
      idx: sheetIdx,
      name: sName,
      xml: `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">${views}${colsXml}<sheetData>${rowsXml.join("")}</sheetData></worksheet>`,
    });
  }

  if (errors.length) {
    console.error(`FAIL: ${errors.length} formula error(s) detected:`);
    for (const e of errors) console.error(`  - ${e}`);
    process.exit(1);
  }

  const customFmts = NUM_FMTS.filter((f) => f.id >= 164).map((f) => `<numFmt numFmtId="${f.id}" formatCode="${esc(f.code)}"/>`).join("");
  const stylesXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <numFmts count="${NUM_FMTS.filter((f) => f.id >= 164).length}">${customFmts}</numFmts>
  <fonts count="3">
    <font><sz val="10.5"/><color rgb="FF0F172A"/><name val="Calibri"/></font>
    <font><b/><sz val="10.5"/><color rgb="FF${theme.headerText}"/><name val="Calibri"/></font>
    <font><b/><sz val="10.5"/><color rgb="FF0F172A"/><name val="Calibri"/></font>
  </fonts>
  <fills count="6">
    <fill><patternFill patternType="none"/></fill>
    <fill><patternFill patternType="gray125"/></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FF${theme.headerFill}"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FF${theme.zebraFill}"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FF${theme.totalFill}"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FF${theme.sectionFill}"/></patternFill></fill>
  </fills>
  <borders count="3">
    <border><left/><right/><top/><bottom/><diagonal/></border>
    <border><left style="thin"><color rgb="FF${theme.border}"/></left><right style="thin"><color rgb="FF${theme.border}"/></right><top style="thin"><color rgb="FF${theme.border}"/></top><bottom style="thin"><color rgb="FF${theme.border}"/></bottom><diagonal/></border>
    <border><top style="thin"><color rgb="FF0F172A"/></top><bottom style="double"><color rgb="FF0F172A"/></bottom><left/><right/><diagonal/></border>
  </borders>
  <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
  <cellXfs count="${xfs.length}">${xfs.join("")}</cellXfs>
</styleSheet>`;

  const sstXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" count="${sharedStrings.length}" uniqueCount="${sharedStrings.length}">${sharedStrings.map((s) => `<si><t xml:space="preserve">${esc(s)}</t></si>`).join("")}</sst>`;

  const wbXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheets>${sheetXmls.map((s) => `<sheet name="${esc(s.name)}" sheetId="${s.idx}" r:id="rId${s.idx}"/>`).join("")}</sheets>
</workbook>`;

  const wbRels = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  ${sheetXmls.map((s) => `<Relationship Id="rId${s.idx}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${s.idx}.xml"/>`).join("")}
  <Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
  <Relationship Id="rIdSst" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/>
</Relationships>`;

  const rootRels = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
</Relationships>`;

  const contentTypes = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
  <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
  <Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/>
  ${sheetXmls.map((s) => `<Override PartName="/xl/worksheets/sheet${s.idx}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>`).join("")}
</Types>`;

  const entries = [
    { name: "[Content_Types].xml", data: contentTypes },
    { name: "_rels/.rels", data: rootRels },
    { name: "xl/workbook.xml", data: wbXml },
    { name: "xl/_rels/workbook.xml.rels", data: wbRels },
    { name: "xl/styles.xml", data: stylesXml },
    { name: "xl/sharedStrings.xml", data: sstXml },
    ...sheetXmls.map((s) => ({ name: `xl/worksheets/sheet${s.idx}.xml`, data: s.xml })),
  ];

  const absOut = resolve(outPath);
  mkdirSync(dirname(absOut), { recursive: true });
  const zipBuf = writeZip(entries);
  writeFileSync(absOut, zipBuf);

  for (const w of warnings) console.log(`WARN: ${w}`);
  console.log(`OK: Built ${absOut} (${zipBuf.length.toLocaleString()} bytes, ${sheetXmls.length} sheet(s), ${totalFormulas} formula(s), 0 errors).`);
}

// ---------- Audit XLSX ----------
function auditWorkbook(xlsxPath) {
  const zip = readZip(readFileSync(xlsxPath));
  const wbXml = zip.get("xl/workbook.xml")?.toString("utf8") ?? "";
  const relsXml = zip.get("xl/_rels/workbook.xml.rels")?.toString("utf8") ?? "";
  const relMap = new Map();
  for (const m of relsXml.matchAll(/<Relationship\b[^>]*Id="([^"]+)"[^>]*Target="([^"]+)"/g)) {
    relMap.set(m[1], m[2].replace(/^\/+/, "").startsWith("xl/") ? m[2].replace(/^\/+/, "") : `xl/${m[2].replace(/^\/+/, "")}`);
  }
  const errs = [];
  let sheets = 0, formulas = 0, cells = 0;
  for (const sm of wbXml.matchAll(/<sheet\b[^>]*name="([^"]+)"[^>]*r:id="([^"]+)"/g)) {
    sheets++;
    const name = sm[1];
    const target = relMap.get(sm[2]);
    const xml = target ? zip.get(target)?.toString("utf8") ?? "" : "";
    let sCells = 0, sFormulas = 0;
    for (const cm of xml.matchAll(/<c\b([^>]*)>([\s\S]*?)<\/c>/g)) {
      sCells++; cells++;
      const ref = /\br="([^"]+)"/.exec(cm[1])?.[1] ?? "?";
      const t = /\bt="([^"]+)"/.exec(cm[1])?.[1] ?? "";
      const f = /<f\b[^>]*>([\s\S]*?)<\/f>/.exec(cm[2])?.[1];
      const v = /<v>([\s\S]*?)<\/v>/.exec(cm[2])?.[1] ?? "";
      if (f !== undefined) { sFormulas++; formulas++; }
      if (t === "e" || ERR_TOKENS.has(v.trim())) errs.push(`${name}!${ref}: ${v.trim()}${f ? ` (=${f})` : ""}`);
    }
    console.log(`Sheet "${name}": ${sCells} non-empty cells, ${sFormulas} formula(s)`);
  }
  if (errs.length) {
    console.error(`FAIL: ${errs.length} error cell(s):\n  - ${errs.join("\n  - ")}`);
    process.exit(1);
  }
  console.log(`AUDIT OK: ${sheets} sheet(s), ${cells} cells, ${formulas} formula(s), 0 formula errors.`);
}

const [, , cmd, arg1, arg2] = process.argv;
if (cmd === "build" && arg1 && arg2) buildWorkbook(arg1, arg2);
else if (cmd === "audit" && arg1) auditWorkbook(arg1);
else {
  console.error("Usage:\n  node xlsx_studio.mjs build <spec.json> <output.xlsx>\n  node xlsx_studio.mjs audit <workbook.xlsx>");
  process.exit(1);
}
