---
name: xlsx-studio
description: Create, model, format, and audit Excel (.xlsx) spreadsheets, financial models, KPI trackers, and tabular workbooks with live formulas.
---

# XLSX Studio — Executive Spreadsheet Modeler & Formula Auditor

Never hand-compute summary rows as dead static numbers when building an `.xlsx` deliverable. Write a structured JSON workbook spec and compile it with the zero-dependency `xlsx_studio.mjs` engine so every calculated cell holds a real Excel formula (`=SUM(...)`, `=AVERAGE(...)`, `=IFERROR(...)`), pre-computed cached values render immediately in Syph's previewer, and formula errors are caught before finishing.

## Workflow

1. **Ground source numbers first:**
   - Read any input CSV/XLSX/JSON files or connector records before modeling. Never invent figures; put assumptions on a dedicated `Assumptions` or `Inputs` sheet or top block so formulas reference them cleanly.

2. **Write `_sheet/<slug>.json` with `write_file`:**
   ```json
   {
     "theme": "navy",
     "sheets": [
       {
         "name": "KPI Summary",
         "freezeRows": 1,
         "columns": [
           { "header": "Segment", "width": 26, "align": "left" },
           { "header": "Q3 Revenue", "width": 16, "format": "currency" },
           { "header": "Q4 Revenue", "width": 16, "format": "currency" },
           { "header": "QoQ Growth", "width": 14, "format": "percent" }
         ],
         "rows": [
           ["Enterprise", 840000, 1025000, "=(C2-B2)/B2"],
           ["Mid-Market", 410000, 465000, "=(C3-B3)/B3"],
           { "cells": ["Total", "=SUM(B2:B3)", "=SUM(C2:C3)", "=(C4-B4)/B4"], "style": "total" }
         ]
       }
     ]
   }
   ```
   - **Themes (`theme`):** `"navy"` (default finance/board), `"emerald"` (ops/supply chain), `"slate"` (engineering/data).
   - **Column `format` values:** `"general"`, `"integer"` (`#,##0`), `"decimal"` (`#,##0.00`), `"currency"` (`$#,##0`), `"currency_cents"` (`$#,##0.00`), `"percent"` (`0.0%`), `"multiplier"` (`0.0"x"`), `"date"` (`yyyy-mm-dd`).
   - **Row `style` values:** `"normal"` (default), `"section"` (bold subheader band), `"total"` (bold summary row with top/bottom borders).
   - **Formulas:** Prefix strings with `=`. Supported cached evaluation covers `SUM`, `AVERAGE`, `MIN`, `MAX`, `COUNT`, `ROUND`, `ABS`, `IF`, `IFERROR`, cell/range refs (`B2:B10`), cross-sheet refs (`Inputs!B2` or `'Unit Economics'!C4`), and `+ - * /`. Remember row `1` is the column header row, so data rows start at row `2`.

3. **Compile & audit via `shell`:**
   ```bash
   node "<skill_folder>/scripts/xlsx_studio.mjs" build _sheet/<slug>.json <output>.xlsx
   ```
   - To inspect or audit any existing `.xlsx` workbook for `#REF!`/`#DIV/0!`/`#VALUE!` errors or hardcoded total rows:
   ```bash
   node "<skill_folder>/scripts/xlsx_studio.mjs" audit <workbook>.xlsx
   ```
   - Fix any reported formula errors and re-run `build` until it exits `0` with zero formula errors.
