# Research report: build and proofreading reference

Read before the first build of the research-report-pdf skill.

## 7. Build

The kit turns `report.json`, `sources.py`, `figures.py` and `content/*.html` into the PDF. Run its scripts from the workspace by their path (`cwd: "."`), as in `python reports/<slug>/build/make.py`, and edit its files with `write_file` and `edit_file`.

1. Look at the example first: `report.json`, `sources.py`, `content/*.html` and the end of `figures.py` build a 14-page sample of the design. Then replace them with the report's own.
2. Fill `report.json`: the cover text, footer, PDF metadata, the content parts in order, `cards_under` (the id of the subsection that holds the recommendation cards, so the cards appear under it in the bookmarks), and `output`, the PDF's file name one level up, like `../The-Report-Title-Client-Research-YYYY-MM-DD.pdf`.
3. Register sources in `sources.py`, and cite them in the content with `{{c:key}}` or `{{c:key1,key2}}`.
4. Write `content/*.html` as HTML fragments built from the components in Appendix A, one file per part. Every h2 and h3 needs an `id` (and `data-num` to be numbered) to appear in the contents and the bookmarks. Sections use `<h2 class="section">`; unnumbered pages use `<h2 class="plain">`.
5. Put data, scores and charts in `figures.py` (its helpers are listed in `research-report-kit`). Register charts in `FIGURES` (placed with `{{fig:name}}`) and every number the text repeats in `VALUES` (placed with `{{val:key}}`), so the text, tables and charts cannot disagree.
6. Run `python reports/<slug>/build/make.py`. It builds twice (hidden page markers first, then real page numbers), writes the PDF, makes proof images in `proof/`, and runs the automatic checks. It ends with "all checks passed", or lists each problem marked `!` and exits with 1. Fix them and run it again until it passes.

Other placeholders: `{{toc}}`, `{{sources}}`, and `{{n_sources}}` (which also works in `cover_meta`).

## 8. Proofread like an editor

- Fix every problem the build marks with `!`: figure text off the canvas, colliding labels or labels crossing a divider, box text that does not fit, near-empty pages, fonts not embedded as TrueType, leftover placeholders, em dashes, doubled words, mixed spelling and duplicated bookmarks. An unknown source key, figure or value stops the build with a message.
- Look at the pages once the checks pass, not after every rebuild. `proof/sheet-N.png` shows eight pages at a time, and `python reports/<slug>/build/proof.py 12 13` writes `proof/zoom-12.png` and `proof/zoom-13.png` at 100 dpi (file page numbers, the cover being 1).
  - If screenshots reach you as images (each image is removed after one step, so write down what you saw, page by page, before moving on): start `python -m http.server 8765 --bind 127.0.0.1 --directory reports/<slug>/build/proof` as a background command, open `http://localhost:8765/sheet-1.png` with `browser_open`, and call `browser_screenshot`; do the same for each sheet and zoom. After a rebuild add `?v=2` (then 3, and so on) so the browser does not show an old image. Stop the server with `stop_command` at the end.
  - If you cannot see images, or the in-app browser is not available, the checks still catch near-empty pages, overflowing figure text, fonts and leftovers. Say in the delivery message that the layout was checked automatically, and ask the user to look over the charts.
- Each section starts on a new page; no page is less than a third full except the last page of a section; no heading sits at the bottom of a page; no table, list or glossary pushes a single row onto the next page; the contents fit on one page.
- Zoom in on the pages with a chart, diagram, dense table or screenshot, and on any page a sheet showed a problem on. Check for colliding labels, text outside boxes, and charted numbers that differ from the text.
- Check consistency: tiles, findings, the verdict and the body use the same numbers; the cover counts are right; figures are numbered in order; cross-references point to the right sections.
- Fix layout by trimming words or tightening spacing (heading, callout, figure and glossary margins in `style.css`), never by shrinking body text below 9.5pt.
- Read the executive summary and the recommendations once more against the notes.

## 10. Lessons from the reference build

- Chromium embeds system OTF (CFF) fonts as Type 3 and cannot use Type 1 fonts, so the kit bundles static TTFs under private family names (`fonts.css`). Use only those families (ReportSerif, ReportSans, ReportDisplay, ReportMono) in content and figures; the font check fails on anything else.
- PDF text extraction skips text that is 1px or clipped, so the page markers are 4px white text, absolutely positioned inside headings that have `position: relative`.
- Chromium's own PDF outline repeats the text of headings that start a page and keeps text-transform, so `merge.py` builds the bookmarks from `toc.json`. pypdf keeps named destinations, so contents and citation links survive the merge; the tag tree does not.
- SVG text never wraps. Measure it with the real font (`figures.text_width`) and split lines yourself; `box()` does this and warns when the lines do not fit.
- `white-space: nowrap` on code blows out table columns, so reference tables use `class="fixed"` with a `colgroup`.
- Header and footer templates cannot use web fonts, so the footer uses a system sans.
- The cover is its own HTML page with `@page { margin: 0 }`; an `@page` rule in the body CSS would override the PDF margins.
- Put each chart label on the side away from dividers and neighbours (`place={"Name": "left"}` in `quadrant`); the build warns about collisions.
