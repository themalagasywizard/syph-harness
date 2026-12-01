# Research report: writing reference

Read at the writing stage of the research-report-pdf skill.

## 4. Report architecture

Default outline; rename the parts to fit the topic but keep the logic.

1. **Cover**: a kicker (Research report · date), the thesis as a two-line serif title, a one-line subtitle, an italic note naming everything covered, ring art (a core label and five layers of the subject), and three meta columns (Prepared for, Scope with counts, Baseline).
2. **Contents**, on one page.
3. **About this report**: the question as the lead; a "How to read it" table (part, the question it answers, read it if); then two columns covering scope and date, names that needed interpreting, what we mean by the key term, and the disclosure.
4. **Executive summary**, two pages: the thesis in a lead paragraph, six number tiles, ten findings (full-sentence headlines with about sixty words of evidence each), the dark "Where our product stands" verdict (strengths and gaps in bold, score today and projected, the positioning we recommend), and the six moves that matter most.
5. **Section 1, the landscape**: definition and anatomy diagram, why it matters now, segments or camps, adoption and money, convergence and table stakes, standards, economics, the capability trend, trust and security.
6. **Section 2, deep dives**, about a page per player: a facts strip (type, code and models, surfaces, scale), a lead paragraph with the defining numbers, two columns (architecture; platform or business and reception), what stands out, weaknesses, and "Take for us". End with a "rest of the field" table.
7. **Section 3, ratings**: how we scored, the reception table, the technical heat table, the quadrant, over- and under-rated, and the take.
8. **Section 4, philosophy, open problems and the next two years**: a debates table, an open-problems grid, a forecasts table, principles, and the take.
9. **Section 5, our product**: where it stands (architecture diagram with numbered markers), strengths, a capability matrix, the scorecard, interface patterns with cropped screenshots, recommendations (summary table, bands, cards), the first 90 days, KPIs, what not to do, and the bottom line.
10. **Appendix**: method and caveats (with the sensitivity result), code references, glossary, and sources numbered by first citation, with an "also consulted" list.

A full landscape runs 35 to 45 pages including the appendix; a narrower question 12 to 20. Write the executive summary last.

## 6. Design system

- A4 portrait. Margins 19 mm top, 21 mm bottom, 24 mm at the sides. The footer carries the report title · client · date on the left and "page / total" on the right, in small grey sans.
- Type: Source Serif 4 for body text (10.4pt, line height 1.5); Inter for tables, captions, callouts and labels; Inter Display for headings; JetBrains Mono for code. All are bundled as static TTFs.
- Colour: ink #15171c, muted #6a707b, hairlines #e3e6ea; blues #257de0 and #1757ac for the field; orange #f47230 only for our product (its chart marks and table rows, and "Take for us" boxes); a dark #14161a box for the verdict; a #0d0e10 cover with an orange kicker.
- Each section starts on a new page with a small blue "SECTION N" kicker over a 25pt title and a serif lead paragraph. Subsections are 14pt with a blue number; small uppercase labels mark blocks inside them.
- Charts are inline SVG on a canvas 660 units wide. One point per chart, a title that states it, a subtitle that says exactly what is plotted, and a source caption. Use direct labels rather than legends where possible, light grids, and values at the ends of rows. No pies, 3D or dual axes. Heat tables use the blue sequential ramp.
- Crop screenshots to the region that matters (about 760 by 580 px) before placing two side by side, so their text stays readable.
- Appendix A lists every component and its classes.

## Appendix A: component sheet

```html
<!-- Section opener; subsections; small block label -->
<h2 class="section" id="s2" data-num="2">Deep dives</h2>
<p class="section-lead">What this section answers, in one or two sentences.</p>
<h3 id="s2-1" data-num="2.1">Product A (Vendor)</h3>
<h5>Architecture</h5>

<!-- Unnumbered page: contents, about, executive summary, appendix -->
<h2 class="plain" id="toc">Contents</h2>
{{toc}}

<!-- About page: guide table, then two columns -->
<table class="compact guide"><thead><tr><th style="width:24%">Part</th><th style="width:48%">The question it answers</th><th>Read it if</th></tr></thead><tbody>...</tbody></table>
<div class="two about"><div><h5>Scope and date</h5><p>...</p></div><div><h5>Disclosure</h5><p>...</p></div></div>

<!-- Executive summary: six tiles, ten findings, verdict -->
<div class="tiles"><div class="tile"><div class="tl">Label</div><div class="tv">71.2%</div><div class="td">Context{{c:key}}</div></div> ...</div>
<div class="findings"><div class="finding"><div class="fn">01</div><div class="fh">A claim as a full sentence.</div><p>Evidence.{{c:key}}</p></div> ...</div>
<div class="verdict"><span class="ct">Where our product stands</span><p>Strengths and gaps in <strong>bold</strong>.</p>
<p class="sans">Score today {{val:ours_today}}/100, about {{val:ours_target}} after the roadmap. <strong>Positioning.</strong></p></div>

<!-- Callouts and quote -->
<div class="callout"><span class="ct">Why it matters</span><p>...</p></div>
<div class="callout take"><span class="ct">Take for our product</span><p>... (R1, R7)</p></div>
<div class="quote">"Quotation."<span class="by">Name, source, date{{c:key}}</span></div>

<!-- Deep dive: facts strip (four cells) and two columns -->
<div class="facts"><div><div class="fl">Type</div><div class="fv">...</div></div> ...</div>
<div class="two"><div><h5>Architecture</h5><ul><li>...</li></ul></div><div><h5>Business and reception</h5><ul><li>...</li></ul></div></div>

<!-- Figures: chart, narrow image, two screenshots -->
<figure><div class="ft">Figure 1. A title that states the point</div><div class="fs">What is plotted, unit, version.</div>
{{fig:name}}<figcaption>Source: ...{{c:key}}</figcaption></figure>
<figure class="narrow"><img src="img/page.jpg" alt="..."></figure>
<div class="shots"><img src="img/before.jpg" alt="..."><img src="img/after.jpg" alt="..."></div>

<!-- Tables: compact; capability matrix; fixed layout for code references -->
<table class="compact"><thead><tr><th style="width:24%">...</th><th>...</th></tr></thead><tbody><tr><td><strong>...</strong></td><td>...</td></tr></tbody></table>
<table class="compact matrix"><thead><tr><th class="l">Capability</th><th class="own">Ours</th><th>Product A</th></tr></thead>
<tbody><tr><td class="l">...</td><td class="own"><span class="dot d2"></span></td><td><span class="dot d1"></span></td></tr></tbody></table>
<!-- dots: d2 built in, d1 partial, d0 absent; <span class="dq">?</span> not documented -->
<table class="compact fixed"><colgroup><col style="width:33%"><col style="width:53%"><col style="width:14%"></colgroup>...</table>

<!-- Recommendations: pills, band, card -->
<span class="pill p0">P0</span> <span class="pill p1">P1</span> <span class="pill p2">P2</span>
<h4 class="band">P0: fix what blocks trust and cost (weeks 1 to 6)</h4>
<div class="rec-card">
<h4><span class="rid">R1</span> A move named as an outcome <span class="pill p0">P0</span></h4>
<p><span class="lbl">Why</span>Evidence, with the code location (<code>src/file.ts:24–35</code>).{{c:key}}</p>
<p><span class="lbl">How</span></p><ul><li><strong>A concrete change.</strong> Where and how.</li></ul>
<p class="metric"><span class="lbl">Measure</span>The metric and its target.</p>
</div>

<!-- Appendix -->
<dl class="gloss"><dt>Term</dt><dd>Definition.</dd></dl>
{{sources}}

<!-- Utilities: .small (sans note), .muted, .pb (page break before), .avoid (keep together), td.p (no wrap) -->
```
