---
name: docx-studio
description: Author and format Word (.docx) executive memos, client proposals, SOWs, RFCs, contracts, and structured business documents.
---

# DOCX Studio — Executive Word Document Builder

Build clean, editable Microsoft Word (`.docx`) documents from a structured JSON specification compiled by the zero-dependency `docx_studio.mjs` engine so typography, headings, metadata tables, shaded callout cards, lists, and data tables render cleanly in Word, Google Docs, and Syph's preview panel.

## Workflow

1. **Structure the document before drafting:**
   - Lead with the decision, recommendation, or scope summary (BLUF) before background detail.
   - Keep paragraphs crisp (2–4 sentences) and use tables or bullet lists for dense comparisons, deliverables, timelines, or pricing.

2. **Write `_doc/<slug>.json` with `write_file`:**
   ```json
   {
     "title": "Q1 Platform Migration Proposal",
     "subtitle": "Zero-downtime cutover plan, staffing, and risk controls",
     "accent": "1E3A5F",
     "meta": [
       ["Prepared for", "Executive Steering Committee"],
       ["Author", "Infrastructure Architecture"],
       ["Date", "2026-12-04"],
       ["Status", "Ready for Approval"]
     ],
     "blocks": [
       { "type": "callout", "tone": "info", "title": "Executive Summary", "text": "Migrating billing workloads in **two phased waves** cuts monthly compute spend by **34%** with zero customer downtime." },
       { "type": "h1", "text": "1. Scope & Architecture" },
       { "type": "p", "text": "All stateless API workers move first, followed by read-replica promotion and *transactional cutover*." },
       { "type": "bullets", "items": ["Wave 1: Edge routing and stateless services", "Wave 2: Primary database switchover with 5-minute rollback window"] },
       { "type": "h2", "text": "1.1 Milestone Schedule & Cost" },
       {
         "type": "table",
         "headers": ["Phase", "Window", "Owner", "Budget"],
         "rows": [
           ["Wave 1 — Stateless", "Weeks 1–2", "Core Platform", "$14,000"],
           ["Wave 2 — Data Cutover", "Week 3", "DBA & SRE", "$8,500"]
         ],
         "summaryRow": ["Total", "3 Weeks", "All Teams", "$22,500"]
       }
     ]
   }
   ```
   - **Inline formatting:** `**bold**` and `*italic*` inside `p`, `callout`, list items, and table cells are automatically converted into native Word runs.
   - **Block types (`blocks`):**
     - `h1`, `h2`, `h3`: `{ "type": "h1", "text": "..." }`
     - `p`: `{ "type": "p", "text": "..." }`
     - `callout`: `{ "type": "callout", "tone": "info" | "success" | "warn", "title": "...", "text": "..." }`
     - `bullets` / `numbered`: `{ "type": "bullets", "items": ["...", "..."] }`
     - `table`: `{ "type": "table", "headers": [...], "rows": [[...]], "summaryRow": [...] }`
     - `pageBreak`: `{ "type": "pageBreak" }`

3. **Compile via `shell`:**
   ```bash
   node "<skill_folder>/scripts/docx_studio.mjs" build _doc/<slug>.json <output>.docx
   ```
   - Verify the command exits `0` and confirm word/section counts match the requested deliverable.
