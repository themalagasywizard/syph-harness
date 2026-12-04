#!/usr/bin/env node
// Zero-dependency OOXML .docx builder for Syph.
import { deflateRawSync } from "node:zlib";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";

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
  const locals = [], centrals = [];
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

const esc = (s) => String(s ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

function inlineRuns(text, baseOpts = {}) {
  const src = String(text ?? "");
  const parts = [];
  const re = /\*\*([^*]+)\*\*|\*([^*]+)\*/g;
  let last = 0, m;
  while ((m = re.exec(src)) !== null) {
    if (m.index > last) parts.push({ text: src.slice(last, m.index), bold: baseOpts.bold, italic: baseOpts.italic });
    if (m[1] !== undefined) parts.push({ text: m[1], bold: true, italic: baseOpts.italic });
    else parts.push({ text: m[2], bold: baseOpts.bold, italic: true });
    last = re.lastIndex;
  }
  if (last < src.length || !parts.length) parts.push({ text: src.slice(last), bold: baseOpts.bold, italic: baseOpts.italic });

  return parts.map((p) => {
    const rPr = [];
    if (p.bold) rPr.push("<w:b/>");
    if (p.italic) rPr.push("<w:i/>");
    if (baseOpts.color) rPr.push(`<w:color w:val="${baseOpts.color}"/>`);
    if (baseOpts.sz) rPr.push(`<w:sz w:val="${baseOpts.sz}"/>`);
    return `<w:r>${rPr.length ? `<w:rPr>${rPr.join("")}</w:rPr>` : ""}<w:t xml:space="preserve">${esc(p.text)}</w:t></w:r>`;
  }).join("");
}

function pXml(text, { style, numId, spacingAfter = 140, spacingBefore = 0, bold, color, sz, align } = {}) {
  const pPr = [];
  if (style) pPr.push(`<w:pStyle w:val="${style}"/>`);
  if (numId) pPr.push(`<w:numPr><w:ilvl w:val="0"/><w:numId w:val="${numId}"/></w:numPr>`);
  if (align) pPr.push(`<w:jc w:val="${align}"/>`);
  pPr.push(`<w:spacing w:before="${spacingBefore}" w:after="${spacingAfter}"/>`);
  return `<w:p><w:pPr>${pPr.join("")}</w:pPr>${inlineRuns(text, { bold, color, sz })}</w:p>`;
}

function buildDocx(specPath, outPath) {
  const spec = JSON.parse(readFileSync(specPath, "utf8"));
  if (!spec.title && (!Array.isArray(spec.blocks) || !spec.blocks.length)) {
    throw new Error("Spec must define a `title` or non-empty `blocks` array.");
  }
  const accent = String(spec.accent || "1E3A5F").replace(/^#/, "").toUpperCase();
  const bodyXml = [];
  let words = 0;
  const countWords = (s) => { words += String(s ?? "").trim().split(/\s+/).filter(Boolean).length; };

  if (spec.title) {
    countWords(spec.title);
    bodyXml.push(pXml(spec.title, { style: "Title", spacingBefore: 0, spacingAfter: 80, bold: true, color: accent, sz: 48 }));
  }
  if (spec.subtitle) {
    countWords(spec.subtitle);
    bodyXml.push(pXml(spec.subtitle, { style: "Subtitle", spacingBefore: 0, spacingAfter: 200, color: "475569", sz: 24 }));
  }

  if (Array.isArray(spec.meta) && spec.meta.length) {
    const rows = spec.meta.map(([k, v]) => {
      countWords(k); countWords(v);
      return `<w:tr>
        <w:tc><w:tcPr><w:tcW w:w="2400" w:type="dxa"/><w:shd w:val="clear" w:fill="F1F5F9"/></w:tcPr>${pXml(k, { bold: true, color: "334155", sz: 19, spacingAfter: 40 })}</w:tc>
        <w:tc><w:tcPr><w:tcW w:w="6960" w:type="dxa"/><w:shd w:val="clear" w:fill="F8FAFC"/></w:tcPr>${pXml(v, { color: "0F172A", sz: 19, spacingAfter: 40 })}</w:tc>
      </w:tr>`;
    }).join("");
    bodyXml.push(`<w:tbl><w:tblPr><w:tblW w:w="9360" w:type="dxa"/><w:tblBorders>
      <w:top w:val="single" w:sz="6" w:color="CBD5E1"/><w:bottom w:val="single" w:sz="6" w:color="CBD5E1"/>
      <w:insideH w:val="single" w:sz="4" w:color="E2E8F0"/><w:left w:val="none"/><w:right w:val="none"/><w:insideV w:val="none"/>
    </w:tblBorders></w:tblPr>${rows}</w:tbl>`);
    bodyXml.push(pXml("", { spacingAfter: 120 }));
  }

  const TONES = {
    info: { fill: "EFF6FF", border: accent, titleColor: accent },
    success: { fill: "ECFDF5", border: "059669", titleColor: "065F46" },
    warn: { fill: "FFFBEB", border: "D97706", titleColor: "92400E" },
  };

  for (const b of spec.blocks || []) {
    if (b.type === "h1") {
      countWords(b.text);
      bodyXml.push(pXml(b.text, { style: "Heading1", spacingBefore: 280, spacingAfter: 100, bold: true, color: accent, sz: 32 }));
    } else if (b.type === "h2") {
      countWords(b.text);
      bodyXml.push(pXml(b.text, { style: "Heading2", spacingBefore: 220, spacingAfter: 80, bold: true, color: "1E293B", sz: 26 }));
    } else if (b.type === "h3") {
      countWords(b.text);
      bodyXml.push(pXml(b.text, { style: "Heading3", spacingBefore: 160, spacingAfter: 60, bold: true, color: "334155", sz: 23 }));
    } else if (b.type === "p") {
      countWords(b.text);
      bodyXml.push(pXml(b.text, { spacingAfter: 140, color: "1E293B", sz: 21 }));
    } else if (b.type === "callout") {
      const t = TONES[b.tone] || TONES.info;
      countWords(b.title); countWords(b.text);
      const inner = [
        b.title ? pXml(b.title, { bold: true, color: t.titleColor, sz: 22, spacingAfter: 60 }) : "",
        pXml(b.text || "", { color: "1E293B", sz: 21, spacingAfter: 40 }),
      ].filter(Boolean).join("");
      bodyXml.push(`<w:tbl><w:tblPr><w:tblW w:w="9360" w:type="dxa"/><w:tblBorders>
        <w:left w:val="single" w:sz="24" w:color="${t.border}"/><w:top w:val="single" w:sz="4" w:color="E2E8F0"/>
        <w:right w:val="single" w:sz="4" w:color="E2E8F0"/><w:bottom w:val="single" w:sz="4" w:color="E2E8F0"/>
      </w:tblBorders></w:tblPr><w:tr><w:tc><w:tcPr><w:tcW w:w="9360" w:type="dxa"/><w:shd w:val="clear" w:fill="${t.fill}"/></w:tcPr>${inner}</w:tc></w:tr></w:tbl>`);
      bodyXml.push(pXml("", { spacingAfter: 80 }));
    } else if (b.type === "bullets" || b.type === "numbered") {
      const numId = b.type === "bullets" ? 1 : 2;
      for (const item of b.items || []) {
        countWords(item);
        bodyXml.push(pXml(item, { numId, spacingAfter: 70, color: "1E293B", sz: 21 }));
      }
    } else if (b.type === "table") {
      const headers = b.headers || [];
      const colCount = Math.max(headers.length, ...(b.rows || []).map((r) => r.length));
      const cellW = Math.floor(9360 / Math.max(1, colCount));
      const trs = [];
      if (headers.length) {
        trs.push(`<w:tr>${headers.map((h) => {
          countWords(h);
          return `<w:tc><w:tcPr><w:tcW w:w="${cellW}" w:type="dxa"/><w:shd w:val="clear" w:fill="${accent}"/></w:tcPr>${pXml(h, { bold: true, color: "FFFFFF", sz: 20, spacingAfter: 40 })}</w:tc>`;
        }).join("")}</w:tr>`);
      }
      (b.rows || []).forEach((r, ri) => {
        const fill = ri % 2 === 1 ? "F8FAFC" : "FFFFFF";
        trs.push(`<w:tr>${Array.from({ length: colCount }, (_, ci) => {
          const val = r[ci] ?? "";
          countWords(val);
          return `<w:tc><w:tcPr><w:tcW w:w="${cellW}" w:type="dxa"/><w:shd w:val="clear" w:fill="${fill}"/></w:tcPr>${pXml(val, { color: "1E293B", sz: 20, spacingAfter: 40 })}</w:tc>`;
        }).join("")}</w:tr>`);
      });
      if (Array.isArray(b.summaryRow) && b.summaryRow.length) {
        trs.push(`<w:tr>${Array.from({ length: colCount }, (_, ci) => {
          const val = b.summaryRow[ci] ?? "";
          countWords(val);
          return `<w:tc><w:tcPr><w:tcW w:w="${cellW}" w:type="dxa"/><w:shd w:val="clear" w:fill="EEF2F8"/></w:tcPr>${pXml(val, { bold: true, color: "0F172A", sz: 20, spacingAfter: 40 })}</w:tc>`;
        }).join("")}</w:tr>`);
      }
      bodyXml.push(`<w:tbl><w:tblPr><w:tblW w:w="9360" w:type="dxa"/><w:tblBorders>
        <w:top w:val="single" w:sz="6" w:color="CBD5E1"/><w:bottom w:val="single" w:sz="8" w:color="${accent}"/>
        <w:left w:val="single" w:sz="4" w:color="CBD5E1"/><w:right w:val="single" w:sz="4" w:color="CBD5E1"/>
        <w:insideH w:val="single" w:sz="4" w:color="E2E8F0"/><w:insideV w:val="single" w:sz="4" w:color="E2E8F0"/>
      </w:tblBorders></w:tblPr>${trs.join("")}</w:tbl>`);
      bodyXml.push(pXml("", { spacingAfter: 100 }));
    } else if (b.type === "pageBreak") {
      bodyXml.push(`<w:p><w:r><w:br w:type="page"/></w:r></w:p>`);
    }
  }

  const documentXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <w:body>
    ${bodyXml.join("\n    ")}
    <w:sectPr>
      <w:pgSz w:w="12240" w:h="15840"/>
      <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720"/>
    </w:sectPr>
  </w:body>
</w:document>`;

  const stylesXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri"/><w:sz w:val="21"/></w:rPr></w:rPrDefault></w:docDefaults>
  <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>
  <w:style w:type="paragraph" w:styleId="Title"><w:name w:val="Title"/><w:rPr><w:b/><w:color w:val="${accent}"/><w:sz w:val="48"/></w:rPr></w:style>
  <w:style w:type="paragraph" w:styleId="Subtitle"><w:name w:val="Subtitle"/><w:rPr><w:color w:val="475569"/><w:sz w:val="24"/></w:rPr></w:style>
  <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:rPr><w:b/><w:color w:val="${accent}"/><w:sz w:val="32"/></w:rPr></w:style>
  <w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:rPr><w:b/><w:color w:val="1E293B"/><w:sz w:val="26"/></w:rPr></w:style>
  <w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:rPr><w:b/><w:color w:val="334155"/><w:sz w:val="23"/></w:rPr></w:style>
</w:styles>`;

  const numberingXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:abstractNum w:abstractNumId="0">
    <w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="•"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="540" w:hanging="300"/></w:pPr></w:lvl>
  </w:abstractNum>
  <w:abstractNum w:abstractNumId="1">
    <w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="540" w:hanging="300"/></w:pPr></w:lvl>
  </w:abstractNum>
  <w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>
  <w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num>
</w:numbering>`;

  const docRels = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
  <Relationship Id="rIdNum" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>
</Relationships>`;

  const rootRels = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>`;

  const contentTypes = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
  <Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>
</Types>`;

  const absOut = resolve(outPath);
  mkdirSync(dirname(absOut), { recursive: true });
  const zipBuf = writeZip([
    { name: "[Content_Types].xml", data: contentTypes },
    { name: "_rels/.rels", data: rootRels },
    { name: "word/document.xml", data: documentXml },
    { name: "word/_rels/document.xml.rels", data: docRels },
    { name: "word/styles.xml", data: stylesXml },
    { name: "word/numbering.xml", data: numberingXml },
  ]);
  writeFileSync(absOut, zipBuf);
  console.log(`OK: Built ${absOut} (${zipBuf.length.toLocaleString()} bytes, ${(spec.blocks || []).length} block(s), ~${words} words).`);
}

const [, , cmd, arg1, arg2] = process.argv;
if (cmd === "build" && arg1 && arg2) buildDocx(arg1, arg2);
else {
  console.error("Usage: node docx_studio.mjs build <spec.json> <output.docx>");
  process.exit(1);
}
