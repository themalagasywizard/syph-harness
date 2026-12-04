---
name: pdf-toolkit
description: Inspect PDF files, extract text or structured data, check form fields, and split or merge existing PDFs.
---

# PDF Toolkit — Inspect, Extract, Slice & Merge Existing PDFs

Use this skill when working with **incoming or existing `.pdf` files** (invoices, contracts, filings, statements, manuals, forms). For authoring brand-new designed research reports from scratch, use `research-report-pdf` instead.

## Workflow

1. **Inspect metadata, page count & form fields first:**
   ```bash
   node "<skill_folder>/scripts/pdf_tool.mjs" info <input>.pdf
   ```
   - Checks file size, PDF version, page count, document metadata (`/Title`, `/Author`), and interactive AcroForm field names.

2. **Extract readable text cleanly (zero external dependencies):**
   ```bash
   node "<skill_folder>/scripts/pdf_tool.mjs" extract-text <input>.pdf --out _pdf/extracted.txt
   ```
   - Read `_pdf/extracted.txt` with `read_file` by line ranges (`startLine`/`endLine`) so large multi-page PDFs never flood context.
   - If `extract-text` reports `(0 characters extracted)` on a scanned image-only PDF, inform the user it is a raster scan requiring OCR or vision inspection rather than guessing its text.

3. **Page slicing, merging & table conversion:**
   - If Python with `pypdf` / `pdfplumber` is installed on the machine, `pdf_tool.mjs` automatically uses `pypdf` for lossless page slicing and merging:
     ```bash
     node "<skill_folder>/scripts/pdf_tool.mjs" slice <input>.pdf 1-3,5 <output>.pdf
     node "<skill_folder>/scripts/pdf_tool.mjs" merge <output>.pdf <part1>.pdf <part2>.pdf
     ```
   - When asked to convert PDF financial tables into Excel, extract the text first, parse and cross-check every row/total deterministically, and compile the output workbook with `xlsx-studio`.
