---
name: research-report-kit
description: Build kit for the research-report-pdf skill: Python scripts that turn report.json, sources.py, figures.py and content/*.html into the finished PDF, with proof images and checks. Load it when that skill asks for it.
---

# Research report kit

The build half of `research-report-pdf`: load that skill first for the method and the design. This folder holds `new_report.py` and `kit/`, and its full path is at the end of this text. Copy the kit into the workspace and work on the copy; never edit the files here.

Everything is Python 3.9 or newer, on Windows, macOS and Linux: `python` on Windows (or `py -3`), `python3` on macOS and Linux.

## Start a report

1. Copy the kit: `python "<this folder>/new_report.py" reports/<slug>/build`, run in the workspace (`cwd: "."`). It prints the exact commands for the next steps. Run every script from the workspace (`cwd: "."`) by its path, as below: the scripts find their own folder.
2. Once per computer: `python reports/<slug>/build/make.py --setup`. It creates a shared virtual environment (`%USERPROFILE%\.research-report-kit\venv` on Windows, `~/.cache/research-report-kit/venv` elsewhere), installs pypdf, Pillow, pypdfium2 and Playwright into it, and downloads Playwright's Chromium into Playwright's own cache: about 200 MB the first time. The system Python stays untouched. Run it as a background command and read it with `command_output`.
3. Build the example once if you want to see the design: `python reports/<slug>/build/make.py` gives a 14-page sample. Then replace `report.json`, `sources.py`, `content/*.html` and the data at the end of `figures.py` with the report's own.
4. `python reports/<slug>/build/make.py` downloads the fonts once (into a shared cache), builds in two passes, writes the PDF to the `output` path in `report.json`, makes proof images and runs the checks. It ends with "all checks passed", or lists each problem marked `!` and exits with 1.
5. `python reports/<slug>/build/proof.py 5 12` renders file pages 5 and 12 (the cover is page 1) at 100 dpi as `proof/zoom-05.png` and `proof/zoom-12.png`.

## Files

| File | What it does |
|---|---|
| `report.json` | Cover text, footer, PDF metadata, the content parts in order, `cards_under`, and `output` (the PDF's path, relative to the build folder) |
| `sources.py` | The source registry: key, then title, publisher, date and URL |
| `content/*.html` | The report body as HTML fragments, one file per part |
| `figures.py` | Chart, diagram and table helpers, then the report's data, `FIGURES` and `VALUES` |
| `style.css`, `fonts.css` | The design system, and the bundled fonts under private family names |
| `make.py` | Setup, then every step below in order |
| `fonts.py` | Gets Inter, Source Serif 4 and JetBrains Mono as static TTFs into `fonts/` |
| `build.py` | Assembles `cover.html` and `body.html`: figures, values, numbered headings, contents, citations and sources |
| `render.py` | Prints both pages to PDF with Chromium (Playwright) |
| `pages.py` | Finds the page of every heading from hidden markers, for the contents page and the bookmarks |
| `merge.py` | Joins cover and body, with page labels, bookmarks and metadata |
| `proof.py` | Contact sheets of eight pages, or zoomed renders of chosen pages |
| `checks.py` | Figure warnings, fonts, leftover placeholders, near-empty pages, em dashes, doubled words, mixed spelling, bookmarks |

## Figure helpers in figures.py

- `hbar(rows, label, vmax, ticks, vfmt=fmt, highlight=())`: horizontal bars. `rows` are `(name, value, note)`; names in `highlight` are drawn orange (our product).
- `ranges(rows, label, d0, d1, ticks, legend, vfmt=fmt, right=None, own=False, best_label=None)`: a start dot and an end dot per row, with an optional reference tick. `rows` are `(name, sub, start, end, ref)`.
- `quadrant(points, label, xdom, ydom, xdiv, ydiv, xlabel, ylabel, quads, place=None, strip=None)`: scatter with named quadrants. `place={"Name": "left"}` moves a label; `strip=(label, today, target)` puts our product under the chart.
- `lines(series, label, x0d, x1d, yticks, yfmt=fmt, end_labels=None, highlight=())`: time series, `series={name: [("YYYY-MM-DD", value), ...]}`.
- `box(x, y, w, h, title, lines)`, `arrow(x1, y1, x2, y2, both=False)`, `flag(x, y, n)` and `svg(w, h, body, label)`: diagrams on a canvas 660 units wide.
- `score(values, weights)` and `score_table(kpis, scores, first, extra_col=None, extra=None, own=())`: weighted 0 to 100 scores from 0 to 10 KPI scores, and the heat table.
- `cover_rings(center, layers)`: the cover art; `build.py` calls it with `cover_center` and `cover_layers` from `report.json`.
- `text_width(s, size, weight)` and `wrap(s, width, size)`: measure and wrap SVG text with the real font.

The example at the end of `figures.py` uses each of them.

## When the build stops

- "The build needs ... Run once: ... make.py --setup": setup has not run or has not finished. Read its output with `command_output`; if it failed on the network or a proxy, fix that and run it again.
- "unknown source key", "unknown figure" or "unknown value": add the entry to `sources.py`, `FIGURES` or `VALUES`, or fix the name in the content.
- "unreplaced placeholders": a `{{...}}` in the content with a typo. The placeholders are `{{toc}}`, `{{sources}}`, `{{n_sources}}`, `{{c:key}}`, `{{fig:name}}` and `{{val:key}}`; only `{{n_sources}}` also works in `report.json`.
- "MISSING" from `pages.py`: a heading's hidden marker was not found in the PDF text, usually because the heading is inside an element that is hidden or clipped.
- A Python error in `figures.py`: fix the data or the call it names, then run the build again.
