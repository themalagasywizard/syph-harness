---
name: interactive-canvas
description: Build single-file interactive HTML calculators, architecture diagrams, sortable audit explorers, and live visual widgets for Syph's preview panel.
---

# Interactive Canvas — Self-Contained Analytical Widgets & Explorers

Use this skill when a user asks for an interactive calculator, scenario simulator, architecture explorer, timeline, benchmark dashboard, or rich tabular comparison where live sliders, filters, sorting, and drill-downs beat static Markdown text. (For full multi-section marketing websites and brand landing pages, use `frontend-design` instead.)

## Workflow

1. **Ground all underlying data & formulas first:**
   - Compute real figures from workspace files, connector APIs, or verified sources before writing UI code. Embed the dataset as a clean typed JSON constant at the top of `<script>`.

2. **Author a zero-build, single-file `canvas/<slug>.html` with `write_file`:**
   - Keep everything self-contained in one `.html` file (inline `<style>` + vanilla `<script>`, zero npm/bundler steps, zero external JS framework CDNs that could fail offline).
   - **Visual & typographic discipline:**
     - Clean editorial surface (`#F8FAFC` background, `#FFFFFF` cards with `1px solid #E2E8F0` borders, crisp `#0F172A` ink, tabular numerals `font-variant-numeric: tabular-nums`).
     - Semantic status colors only: `#059669` positive, `#D97706` warning, `#DC2626` critical, `#2563EB` primary interactive control.
   - **Interactive controls that earn their place:**
     - Scenario sliders / numeric inputs that recompute KPIs and SVG bar/line/waterfall charts instantaneously on `input`.
     - Search box, category pills, and clickable column-sort headers on data tables.
     - Interactive node/layer selection on inline SVG architecture or flow diagrams that updates a detail inspector panel.

3. **Verify before finishing:**
   - Ensure zero syntax errors, responsive layout from `640px` to `1440px` (so it fits comfortably inside Syph's side-by-side Preview pane), and sensible initial state on load without requiring clicks first.
   - If live visual verification helps, open `canvas/<slug>.html` via a quick local HTTP server or inspect the written file to confirm every control handler is wired.
