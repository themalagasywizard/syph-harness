---
name: pptx-studio
description: Create executive-grade 16:9 PowerPoint (.pptx) presentations from web research (e.g. morning AI news recaps) or structured CRM/Odoo/business data. Use whenever asked to build a slide deck, presentation, briefing deck, KPI scorecard deck, or pipeline review .pptx.
---

# PPTX Studio — Executive PowerPoint Engine (Syph)

NEVER hand-code raw `python-pptx` coordinates (`Inches(...)`) from scratch. Always synthesize content into a validated JSON spec (`_deck/<slug>.json`) and compile it with the bundled deterministic Swiss-grid engine (`pptx_studio.py`).

## Mandatory 5-Step Procedure

1. **Gather & ground real facts first (zero fabricated numbers):**
   - **Search & synthesize tasks** (e.g. Morning AI News Recap, market radar): Use `web_search` and `web_fetch` to collect verified events, concrete metrics, dates, and source outlet names. If a prior recap exists in `reports/`, check it so you do not repeat yesterday's stories.
   - **Odoo CRM / sales stats decks**: Load Odoo tools with `find_tools("odoo crm")`. Query `odoo_search_read` on `crm.stage` (`fields: "id,name,sequence,is_won"`) and `crm.lead` (`domain: [["type","=","opportunity"]]`, `fields: "name,partner_id,stage_id,expected_revenue,probability,user_id,date_deadline,create_date,team_id"`). Always pass `domain` as an array of arrays (`[["field","op",value]]`). Compute exact totals, stage conversions, and top deals in Python if needed—never estimate or invent figures.
   - **User-provided files / sheets / docs**: Read and compute exact numbers before drafting slides.

2. **Choose 1 theme & plan a varied slide arc (no two consecutive content slides share a layout):**
   - Themes (`meta.theme`):
     - `obsidian_editorial` — Morning AI briefings, tech intelligence, research synthesis
     - `alpine_exec` — CRM/Odoo pipeline reviews, board decks, SaaS KPI & revenue reporting
     - `warm_editorial` — Macro outlook, market analysis, investor letters (Georgia serif headings)
     - `midnight_pulse` — Product launches, developer platforms, pitch decks
     - `forest_signal` — Operations, finance, healthcare, supply chain, sustainability
   - **Recipe A (Search & News Recap, 8–10 slides):**
     `cover` -> `executive_summary` -> `news_briefing_grid` -> `kpi_dashboard` -> `chart_and_insights` -> `two_charts` -> `spotlight_quote` -> `data_table` -> `two_column_comparison` -> `closing_takeaways`
   - **Recipe B (CRM / Odoo Pipeline & KPI Review, 6–8 slides):**
     `cover` -> `kpi_dashboard` -> `funnel_or_process` -> `chart_and_insights` -> `data_table` -> `matrix_2x2` -> `closing_takeaways`

3. **Write `_deck/<slug>.json` with `write_file` obeying strict executive copy discipline:**
   - **Action Titles only:** Every content slide `title` MUST state the takeaway/claim (<= 95 chars, hard max 108), NEVER a lazy 1–3 word topic label like `"AI News"`, `"Overview"`, or `"Q4 Pipeline"`.
   - **Tight scannable copy:** Keep `subtitle` <= 135 chars, card `headline` <= 65 chars, card `body` <= 170 chars (2 crisp sentences max), KPI `value` <= 12 chars (`"$115.8B"`, `"28.6%"`). Put deep nuance, full prose, and raw URLs in `speaker_notes`.
   - **Cite sources:** Populate `source` on every data/news slide. Never leave `{braces}`, `TODO`, `TBD`, `None`, or `nan` anywhere in the JSON.

4. **Validate, compile, and QA-audit in ONE `shell` command:**
   ```powershell
   python -c "import os,subprocess,sys; sys.exit(subprocess.call([sys.executable, os.path.expanduser('~/.syph/skills/pptx-studio/scripts/pptx_studio.py'), *sys.argv[1:]]))" _deck/<slug>.json reports/<slug>-YYYY-MM-DD.pptx --strict
   ```
   - This runs pre-flight lint, strict OOXML 16:9 `.pptx` compilation (Apple Quick Look / Keynote / PowerPoint compliant), XML geometry/overflow/leak QA, and exports an automatic **16:9 mobile/iPhone-ready `.pdf` companion** (`reports/<slug>-YYYY-MM-DD.pdf`).
   - Temporary QA PNGs are written to the OS temp folder automatically. Do **not** save scratch QA PNGs or debug HTML inside `workspace/_deck/` so the chat attachment list stays clean.
   - If exit code is non-zero, read the exact `ERROR`/`WARN` line, tighten or fix `_deck/<slug>.json`, and re-run until stdout prints `DONE: ... passed all validation and QA checks.`
   - If Python reports a missing package, install once via `pip install python-pptx matplotlib pillow` and re-run.

5. **Deliver clearly:**
   - Confirm both saved paths inside `reports/` (`reports/<slug>-YYYY-MM-DD.pptx` and `reports/<slug>-YYYY-MM-DD.pdf`), summarize the deck structure & key verified numbers, and note any data gaps honestly.

---

## Complete `deck_spec.json` Schema Reference

Top-level structure:
```json
{
  "meta": {
    "title": "Full Deck Title",
    "short_title": "Footer Title",
    "subtitle": "Optional deck subtitle",
    "theme": "obsidian_editorial",
    "date": "November 29, 2026",
    "author": "Executive Desk",
    "footer_note": "Fallback footer source note"
  },
  "slides": [ ]
}
```
Common optional fields on every slide: `kicker` (uppercase section eyebrow), `title` (required), `subtitle`, `source`, `speaker_notes`.

### 14 Slide Layouts (Exact Field Names)

1. **`cover`** (dark hero + optional 0–4 stat tiles on right panel):
   `eyebrow`, `title` (<=64), `subtitle` (<=145), `date`, `edition`, `author`, `highlights: [{"label", "value", "note"}]`
2. **`section_divider`** (dark chapter transition):
   `section_number` (`"01"`), `kicker`, `title` (<=64), `subtitle`
3. **`executive_summary`** (dark left BLUF card + right 2–4 pillar cards):
   `lead: {"tag", "metric", "metric_label", "headline", "body"}`, `pillars: [{"headline", "badge", "sentiment", "body"}]`
   (`sentiment`: `"positive"` | `"negative"` | `"warning"` | `"neutral"`)
4. **`kpi_dashboard`** (2–4 top KPI hero cards + bottom `insights` OR `callout`):
   `kpis: [{"label", "value", "delta", "sentiment", "subtext", "highlight": true/false}]`, `insights: [{"tag", "headline", "body"}]` (2–3 cards) OR `callout: "string"`
5. **`news_briefing_grid`** (3 columns or 2x2 grid + dark bottom bar):
   `cards: [{"tag", "source", "headline", "body", "impact"}]` (2–4 cards), `so_what` (<=185)
6. **`chart_and_insights`** (left 62% chart + right dark `hero_stat` + 1–3 `points`):
   `chart: {...}`, `hero_stat: {"label", "value", "note"}`, `points: [{"headline", "body"}]`
7. **`two_charts`** (dual side-by-side charts + dark synthesis bar):
   `left_chart: {...}`, `right_chart: {...}`, `takeaway` (<=185)
8. **`two_column_comparison`** (left baseline vs highlighted right column + verdict):
   `left: {"title", "subtitle", "items": [{"label", "metric", "detail"}]}`, `right: {...}`, `verdict` (<=185)
9. **`timeline_roadmap`** (3–5 horizontal numbered milestones):
   `milestones: [{"date", "headline", "body", "tag"}]`, `callout` (optional)
10. **`data_table`** (clean table + optional bold `summary_row` + `callout`, <=6 cols & <=6 rows):
    `headers: [...]`, `rows: [[...]]`, `summary_row: [...]`, `right_align_cols: [2, 3]`, `col_widths: [2.0, 1.5, ...]`, `callout`
    (Cells starting with `+` or `-` + digits auto-color green/red.)
11. **`spotlight_quote`** (dark editorial quote/finding + 3 evidence cards):
    `quote` (<=240), `attribution`, `context_cards: [{"label", "value", "body"}]`
12. **`funnel_or_process`** (left 3–5 stepped funnel bars + right diagnostic card):
    `stages: [{"name", "sublabel", "value", "conversion", "width_ratio": 1.0..0.35}]`, `panel_title`, `notes_list: [{"headline", "body"}]`
13. **`matrix_2x2`** (4-quadrant strategic grid):
    `quadrants: [{"tag", "title", "bullets": ["...", "...", "..."]}]` (exact length 4)
14. **`closing_takeaways`** (dark closing slide with 2–3 numbered action cards):
    `kicker`, `title`, `subtitle`, `actions: [{"owner", "headline", "body", "horizon"}]`, `closing_note`

### 7 Chart Objects (`chart`, `left_chart`, `right_chart`)
Common optional keys: `title`, `subtitle`, `value_prefix` (`"$"`), `value_suffix` (`"%"`, `"M"`, `"x"`), `decimals` (int), `unit_label`, `highlight_index` (int) or `highlight_indices` (`[0, 4]`).

- `hbar` / `bar` / `funnel`: `{"type": "hbar", "labels": [...], "values": [...]}`
- `grouped_bar` / `line` / `area`: `{"type": "grouped_bar", "labels": [...], "series": [{"name": "Actual", "values": [...]}, {"name": "Target", "values": [...]}]}`
- `donut`: `{"type": "donut", "labels": [...], "values": [...], "center_value": "3-5x", "center_label": "Output Premium"}`
