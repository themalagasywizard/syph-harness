"""Charts, diagrams, score tables and cover art as inline SVG/HTML in the house palette.
Report-specific data and chart calls go at the bottom: register each figure in FIGURES (placed with {{fig:name}})
and each number the text repeats in VALUES (placed with {{val:key}}), so text, tables and charts never disagree."""
import html
import math
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
INK, SEC, GRID, AXIS, SURF = "#191919", "#666666", "#e7e7e7", "#c2c2c2", "#ffffff"
BLUE, ORANGE, AQUA = "#257de0", "#f47230", "#00b894"  # the field, our product (orange is reserved for it), a second field series
SERIES = [BLUE, AQUA, "#8b6fe8", "#9aa3af"]  # colours for field series in line charts
SEQ = {100: "#cce3fd", 150: "#b6d5f8", 200: "#9dc8f7", 250: "#84b9f3", 300: "#6aabf1", 350: "#519ced", 400: "#338ced",
       450: "#257de0", 500: "#2370cd", 550: "#1b64be", 600: "#1757ac", 650: "#0f4a96", 700: "#0e3d7e"}
FONT = 'font-family="ReportSans, Inter, sans-serif"'
NUM = 'style="font-variant-numeric:tabular-nums"'


def esc(s):
    return html.escape(str(s), quote=True)


def t(x, y, s, size=10, fill=INK, anchor="start", weight=400, extra=""):
    return (f'<text x="{x:.1f}" y="{y:.1f}" font-size="{size}" fill="{fill}" text-anchor="{anchor}" '
            f'font-weight="{weight}" {extra}>{esc(s)}</text>')


def svg(w, h, body, label):
    return (f'<svg viewBox="0 0 {w} {h}" width="100%" role="img" aria-label="{esc(label)}" {FONT} '
            f'xmlns="http://www.w3.org/2000/svg" style="display:block">{body}</svg>')


def dot(x, y, fill, r=5, stroke=SURF, sw=2):
    return f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{r}" fill="{fill}" stroke="{stroke}" stroke-width="{sw}"/>'


def fmt(v):
    return f"{v:.1f}".rstrip("0").rstrip(".") if isinstance(v, float) else str(v)


WARNINGS = []  # layout problems found while drawing; build.py saves them and checks.py reports them


def warn(msg):
    print("  ! " + msg)
    WARNINGS.append(msg)


# ---------------------------------------------------------------- text measurement (SVG text never wraps or clips)
_fonts = {}


def text_width(s, size=10, weight=400):
    """Width of s in SVG units, measured with the bundled Inter TTF; falls back to an estimate."""
    name = {400: "Inter-Regular", 500: "Inter-Medium", 600: "Inter-SemiBold", 700: "Inter-Bold"}[
        min((400, 500, 600, 700), key=lambda w: abs(w - weight))]
    try:
        from PIL import ImageFont
        if name not in _fonts:
            _fonts[name] = ImageFont.truetype(os.path.join(HERE, "fonts", name + ".ttf"), 100)
        return _fonts[name].getlength(str(s)) * size / 100
    except Exception:
        return len(str(s)) * size * 0.56


def wrap(s, width, size=9, weight=400):
    lines, cur = [], ""
    for word in str(s).split():
        nxt = (cur + " " + word).strip()
        if cur and text_width(nxt, size, weight) > width:
            lines.append(cur)
            cur = word
        else:
            cur = nxt
    return lines + ([cur] if cur else [])


def check(svg_s, name):
    """Warn about text that runs off the canvas. build.py runs this on every figure."""
    W = float(re.search(r'viewBox="0 0 ([\d.]+)', svg_s).group(1))
    pat = r'<text x="([\d.-]+)" y="[\d.-]+" font-size="([\d.]+)" fill="[^"]*" text-anchor="(\w+)" font-weight="(\d+)"([^>]*)>([^<]*)</text>'
    for m in re.finditer(pat, svg_s):
        if "transform" in m.group(5):
            continue
        x, size, anchor, weight, s = float(m[1]), float(m[2]), m[3], int(m[4]), html.unescape(m[6])
        w = text_width(s, size, weight)
        left = x - (w if anchor == "end" else w / 2 if anchor == "middle" else 0)
        if left < -0.5 or left + w > W + 0.5:
            warn(f"figure {name}: '{s[:48]}' runs off the canvas ({left:.0f} to {left + w:.0f} of {W:.0f})")


# ---------------------------------------------------------------- charts
def hbar(rows, label, vmax, ticks, vfmt=fmt, width=660, label_w=230, row=30, highlight=()):
    """Horizontal bars. rows: [(name, value, note or "")]; names in highlight are drawn orange (our product)."""
    x0, top = label_w, 6
    end = max(text_width(vfmt(v) + (f" · {n}" if n else ""), 10, 600) for _, v, n in rows) + 14
    x1 = width - end
    X = lambda v: x0 + v / vmax * (x1 - x0)
    H = top + row * len(rows) + 22
    b = []
    for v in ticks:
        b.append(f'<line x1="{X(v):.1f}" y1="{top}" x2="{X(v):.1f}" y2="{top + row * len(rows)}" stroke="{GRID if v else AXIS}"/>')
        b.append(t(X(v), top + row * len(rows) + 14, vfmt(v) if v else "0", 9.5, SEC, "middle", extra=NUM))
    for i, (name, v, note) in enumerate(rows):
        y = top + i * row + 6
        w = max(X(v) - x0, 5)
        b.append(t(x0 - 10, y + 12, name, 10, INK, "end", 500))
        b.append(f'<path d="M{x0},{y} h{w - 4:.1f} a4,4 0 0 1 4,4 v10 a4,4 0 0 1 -4,4 h-{w - 4:.1f} z" '
                 f'fill="{ORANGE if name in highlight else BLUE}"/>')
        b.append(t(x0 + w + 8, y + 12, vfmt(v) + (f" · {note}" if note else ""), 10, INK, "start", 600, NUM))
    return svg(width, H, "".join(b), label)


def ranges(rows, label, d0, d1, ticks, legend, vfmt=fmt, right=None, width=660, label_w=200, row=30, own=False, best_label=None):
    """One row per item with a start dot, an end dot and an optional reference tick.
    rows: [(name, sublabel, start, end, ref or None)]. own=True: orange dots, hollow end (today -> target).
    legend: (start label, end label). right(start, end) -> text at the row end (default 'start → end')."""
    right = right or (lambda a, b: f"{vfmt(a)} → {vfmt(b)}")
    top = 30
    x0, x1 = label_w, width - max(text_width(right(a, b), 10, 600) for _, _, a, b, _ in rows) - 24
    X = lambda v: x0 + (v - d0) / (d1 - d0) * (x1 - x0)
    H = top + row * len(rows) + 24
    ca, cb, sb = (ORANGE, SURF, ORANGE) if own else (SEQ[250], SEQ[600], SURF)  # own: filled today, hollow target
    b = [dot(x0 + 4, 12, ca), t(x0 + 14, 16, legend[0], 10, SEC)]
    lx = x0 + 14 + text_width(legend[0], 10) + 22
    b += [dot(lx, 12, cb, stroke=sb), t(lx + 10, 16, legend[1], 10, SEC)]
    if best_label:
        bx = lx + 10 + text_width(legend[1], 10) + 22
        b += [f'<line x1="{bx}" y1="6" x2="{bx}" y2="18" stroke="{INK}" stroke-width="2"/>', t(bx + 8, 16, best_label, 10, SEC)]
    for v in ticks:
        b.append(f'<line x1="{X(v):.1f}" y1="{top - 8}" x2="{X(v):.1f}" y2="{top + row * len(rows) - 8}" stroke="{GRID if v != d0 else AXIS}"/>')
        b.append(t(X(v), top + row * len(rows) + 8, vfmt(v), 9.5, SEC, "middle", extra=NUM))
    for i, (name, sub, a, c, ref) in enumerate(rows):
        y = top + i * row + 6
        b.append(t(0, y + 4, name, 10.5, INK, "start", 600))
        if sub:
            b.append(t(0, y + 15, sub, 8.5, SEC))
        if max(text_width(name, 10.5, 600), text_width(sub or "", 8.5)) > label_w - 12:
            warn(f"ranges '{label}': row label '{name}' is wider than label_w={label_w}")
        b.append(f'<line x1="{X(a):.1f}" y1="{y}" x2="{X(c):.1f}" y2="{y}" stroke="{"#f9c3a6" if own else SEQ[200]}" stroke-width="2"/>')
        if ref is not None:
            b.append(f'<line x1="{X(ref):.1f}" y1="{y - 8}" x2="{X(ref):.1f}" y2="{y + 8}" stroke="{INK}" stroke-width="2"/>')
        b += [dot(X(a), y, ca), dot(X(c), y, cb, stroke=sb)]
        b.append(t(width, y + 4, right(a, c), 10, INK, "end", 600, NUM))
    return svg(width, H, "".join(b), label)


def quadrant(points, label, xdom, ydom, xdiv, ydiv, xlabel, ylabel, quads=("", "", "", ""), place=None, strip=None,
             width=660, height=400, xstep=10, ystep=10):
    """Scatter with quadrant dividers (judgment calls, say so in the subtitle).
    points: {name: (x, y)}; place: {name: "left"|"right"} label side (default right; move labels off dividers and neighbours).
    quads: labels for top-left, top-right, bottom-left, bottom-right. strip: (label, x_now, x_target) for an item with no y."""
    place = place or {}
    x0, x1, y0, y1 = 60, width - 20, height - 80, 14
    X = lambda v: x0 + (v - xdom[0]) / (xdom[1] - xdom[0]) * (x1 - x0)
    Y = lambda v: y0 - (v - ydom[0]) / (ydom[1] - ydom[0]) * (y0 - y1)
    b = []
    v = xdom[0]
    while v <= xdom[1] + 1e-9:
        b += [f'<line x1="{X(v):.1f}" y1="{y1}" x2="{X(v):.1f}" y2="{y0}" stroke="{GRID}"/>', t(X(v), y0 + 14, fmt(v), 9.5, SEC, "middle")]
        v += xstep
    v = ydom[0]
    while v <= ydom[1] + 1e-9:
        b += [f'<line x1="{x0}" y1="{Y(v):.1f}" x2="{x1}" y2="{Y(v):.1f}" stroke="{GRID if v > ydom[0] else AXIS}"/>',
              t(x0 - 6, Y(v) + 3.5, fmt(v), 9.5, SEC, "end")]
        v += ystep
    b += [f'<line x1="{X(xdiv):.1f}" y1="{y1}" x2="{X(xdiv):.1f}" y2="{y0}" stroke="{AXIS}"/>',
          f'<line x1="{x0}" y1="{Y(ydiv):.1f}" x2="{x1}" y2="{Y(ydiv):.1f}" stroke="{AXIS}"/>']
    for (xx, yy, s) in ((X(xdiv) - 8, y1 + 14, quads[0]), (x1 - 6, y1 + 14, quads[1]), (X(xdiv) - 8, y0 - 8, quads[2]), (x1 - 6, y0 - 8, quads[3])):
        if s:
            b.append(t(xx, yy, s.upper(), 8.5, SEC, "end", 600, 'letter-spacing="0.08em"'))
    b.append(t((x0 + x1) / 2, y0 + 30, xlabel, 10, SEC, "middle", 600))
    b.append(t(14, (y0 + y1) / 2, ylabel, 10, SEC, "middle", 600, f'transform="rotate(-90 14 {(y0 + y1) / 2:.1f})"'))
    labels, dots = [], []
    for name, (px, py) in points.items():
        left = place.get(name) == "left"
        b.append(dot(X(px), Y(py), BLUE))
        b.append(t(X(px) + (-9 if left else 9), Y(py) + 4, name, 10, INK, "end" if left else "start", 500))
        w = text_width(name, 10, 500)
        lx = X(px) - 9 - w if left else X(px) + 9
        labels.append((name, (lx, Y(py) - 6, lx + w, Y(py) + 6)))
        dots.append((name, (X(px) - 5, Y(py) - 5, X(px) + 5, Y(py) + 5)))
        if lx < X(xdiv) < lx + w:
            warn(f"quadrant: label '{name}' crosses the vertical divider; put it on the other side with place")
    hit = lambda a, c: a[0] < c[2] and c[0] < a[2] and a[1] < c[3] and c[1] < a[3]
    for i, (n1, b1) in enumerate(labels):
        for n2, b2 in labels[i + 1:] + [d for d in dots if d[0] != n1]:
            if hit(b1, b2):
                warn(f"quadrant: label '{n1}' collides with '{n2}'; move one with place")
    if strip:
        s_label, a, c = strip
        sy = y0 + 58
        b.append(t(x0, sy + 4, s_label, 10, INK, "start", 600))
        b.append(f'<line x1="{X(a) + 8:.1f}" y1="{sy}" x2="{X(c) - 10:.1f}" y2="{sy}" stroke="{ORANGE}" stroke-width="2"/>')
        b.append(f'<path d="M{X(c) - 10:.1f},{sy - 4} L{X(c) - 3:.1f},{sy} L{X(c) - 10:.1f},{sy + 4} z" fill="{ORANGE}"/>')
        b.append(f'<rect x="{X(a) - 5:.1f}" y="{sy - 5}" width="10" height="10" fill="{ORANGE}" transform="rotate(45 {X(a):.1f} {sy})"/>')
        b.append(f'<rect x="{X(c) + 1:.1f}" y="{sy - 5}" width="10" height="10" fill="{SURF}" stroke="{ORANGE}" stroke-width="2" transform="rotate(45 {X(c) + 6:.1f} {sy})"/>')
        b.append(t(X(a), sy + 20, f"today {fmt(a)}", 9.5, INK, "middle", 600))
        b.append(t(X(c), sy + 20, f"target {fmt(c)}", 9.5, INK, "middle", 600))
    return svg(width, height, "".join(b), label)


def lines(series, label, x0d, x1d, yticks, yfmt=fmt, end_labels=None, highlight=(), width=660, height=270):
    """Time series. series: {name: [("YYYY-MM-DD", value), ...]}; field series take SERIES colours in order,
    names in highlight (our product) are orange. end_labels: {name: text} after the last point (direct labels beat legends)."""
    import datetime as dt
    d0, d1 = dt.date.fromisoformat(x0d), dt.date.fromisoformat(x1d)
    end_w = max((text_width(s, 9.5, 600) for s in (end_labels or {}).values()), default=0)
    x0, x1, y0, y1 = 48, width - end_w - 16, height - 38, 30
    X = lambda d: x0 + (d - d0).days / (d1 - d0).days * (x1 - x0)
    Y = lambda v: y0 - (v - yticks[0]) / (yticks[-1] - yticks[0]) * (y0 - y1)
    b = []
    for v in yticks:
        b += [f'<line x1="{x0}" y1="{Y(v):.1f}" x2="{x1}" y2="{Y(v):.1f}" stroke="{GRID if v != yticks[0] else AXIS}"/>',
              t(x0 - 6, Y(v) + 3.5, yfmt(v), 9.5, SEC, "end", extra=NUM)]
    m = dt.date(d0.year, d0.month, 1)
    while m <= d1:
        if m >= d0:
            b.append(t(X(m), y0 + 15, m.strftime("%b"), 9, SEC, "middle"))
        m = dt.date(m.year + (m.month == 12), m.month % 12 + 1, 1)
    lx, cols = x0, iter(SERIES)
    for name, ser in series.items():
        col = ORANGE if name in highlight else next(cols)
        b += [f'<line x1="{lx}" y1="12" x2="{lx + 16}" y2="12" stroke="{col}" stroke-width="2.5" stroke-linecap="round"/>', t(lx + 22, 15.5, name, 10, SEC)]
        lx += 22 + text_width(name, 10) + 18
        pts = [(X(dt.date.fromisoformat(d)), Y(v)) for d, v in ser]
        b.append(f'<polyline points="{" ".join(f"{a:.1f},{c:.1f}" for a, c in pts)}" fill="none" stroke="{col}" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/>')
        b += [dot(a, c, col, r=3, sw=1.5) for a, c in pts]
        if end_labels and name in end_labels:
            b.append(t(pts[-1][0] + 8, pts[-1][1] + 4, end_labels[name], 9.5, INK, "start", 600))
    return svg(width, height, "".join(b), label)


# ---------------------------------------------------------------- diagrams
def box(x, y, w, h, title, lines_=(), fill="#f4f6f9", stroke="#d3d8df", tsize=10.5, lsize=9, accent=None):
    """Rounded box with a bold title and grey lines; long lines wrap to the box width, overflow is reported."""
    o = [f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="8" fill="{fill}" stroke="{accent or stroke}" stroke-width="{1.5 if accent else 1}"/>',
         t(x + 10, y + 17, title, tsize, INK, "start", 600)]
    out = [ln2 for ln in lines_ for ln2 in (wrap(ln, w - 20, lsize) or [""])]
    for i, ln in enumerate(out):
        o.append(t(x + 10, y + 31 + i * 12.5, ln, lsize, SEC))
    if y + 31 + (len(out) - 1) * 12.5 > y + h - 4:
        warn(f"box '{title}': {len(out)} lines do not fit in height {h}")
    return "".join(o)


def arrow(x1, y1, x2, y2, col="#9aa3af", both=False):
    def head(x, y, a):
        p1 = (x - 7 * math.cos(a) + 3.5 * math.sin(a), y - 7 * math.sin(a) - 3.5 * math.cos(a))
        p2 = (x - 7 * math.cos(a) - 3.5 * math.sin(a), y - 7 * math.sin(a) + 3.5 * math.cos(a))
        return f'<path d="M{x:.1f},{y:.1f} L{p1[0]:.1f},{p1[1]:.1f} L{p2[0]:.1f},{p2[1]:.1f} z" fill="{col}"/>'
    a = math.atan2(y2 - y1, x2 - x1)
    return (f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{col}" stroke-width="1.5"/>' + head(x2, y2, a)
            + (head(x1, y1, a + math.pi) if both else ""))


def flag(x, y, n):
    """Orange numbered marker: points from a part of a diagram to the recommendation that changes it."""
    return dot(x, y, ORANGE, r=8) + t(x, y + 3.5, str(n), 9, "#0b0b0b", "middle", 700)


# ---------------------------------------------------------------- score tables (two-axis ratings)
def score(vals, weights):
    """Weighted 0-100 score from 0-10 KPI scores."""
    return round(sum(v * w for v, w in zip(vals, weights)) * 10, 1)


def heat_color(v):
    step = 100 if v < 4 else 150 if v < 5 else 200 if v < 6 else 250 if v < 7 else 350 if v < 8 else 450 if v < 9 else 550 if v < 9.5 else 650
    return SEQ[step], ("#ffffff" if step >= 400 else "#0b0b0b")


def score_table(kpis, scores, first="Name", extra_col=None, extra=None, own=()):
    """Heat table, rows sorted by weighted score, our own rows last in orange.
    kpis: [(label, weight)]; scores: {name: [0-10 per KPI]}; extra: {name: text} shown in a last column titled extra_col."""
    w = [k[1] for k in kpis]
    names = sorted((n for n in scores if n not in own), key=lambda n: -score(scores[n], w)) + [n for n in own if n in scores]
    head = "".join(f'<th class="k">{esc(k)}<br><span class="w">{round(wt * 100)}%</span></th>' for k, wt in kpis)
    rows = []
    for n in names:
        cells = "".join('<td class="hc" style="background:{};color:{}">{}</td>'.format(*heat_color(v), fmt(v)) for v in scores[n])
        cls = (' class="own first"' if n == next((m for m in names if m in own), None) else ' class="own"') if n in own else ""
        ex = f'<td class="{"conf" if extra_col == "Confidence" else "ev"}">{esc(extra[n])}</td>' if extra else ""
        rows.append(f'<tr{cls}><th class="rn">{esc(n)}</th>{cells}<td class="tot">{fmt(score(scores[n], w))}</td>{ex}</tr>')
    exh = f'<th>{esc(extra_col)}</th>' if extra else ""
    return (f'<table class="heat"><thead><tr><th class="rn">{esc(first)}</th>{head}<th class="k">Score<br><span class="w">/100</span></th>{exh}</tr></thead>'
            f'<tbody>{"".join(rows)}</tbody></table>')


# ---------------------------------------------------------------- cover art
def cover_rings(center, layers):
    """Concentric rings around a core label, with one row of text per layer: [(name, descriptor)]."""
    n = len(layers)
    radii = [62 + i * (78 / max(n - 2, 1)) for i in range(max(n - 1, 1))]
    b = ['<g transform="translate(150,150)">']
    shades = ["#424852", "#353a43", "#2c3038", "#24272d", "#202328"]
    for i, r in enumerate(reversed(radii)):
        b.append(f'<circle r="{r:.1f}" fill="none" stroke="{shades[min(len(radii) - 1 - i, 4)]}" stroke-width="1"/>')
    b.append(f'<circle r="36" fill="{ORANGE}"/>' + t(0, 4, center, 11, "#0d0e10", "middle", 600))
    for i, r in enumerate(radii):
        a = math.radians(-90 + i * 77)
        b.append(f'<circle cx="{r * math.cos(a):.1f}" cy="{r * math.sin(a):.1f}" r="3.2" fill="{BLUE}"/>')
    b.append("</g>")
    gap = 208 / max(n - 1, 1)
    for i, (name, desc) in enumerate(layers):
        y = 40 + i * gap
        b += [f'<line x1="320" y1="{y:.1f}" x2="640" y2="{y:.1f}" stroke="#24272d"/>',
              t(320, y - 8, name, 11, "#e4e2dd", "start", 600), t(640, y - 8, desc, 11, "#9aa0a9", "end")]
    return (f'<svg viewBox="0 0 660 300" width="100%" xmlns="http://www.w3.org/2000/svg" font-family="ReportSans, sans-serif" '
            f'aria-label="Cover art">{"".join(b)}</svg>')


# ================================================================ report data and figures (edit below)
FIGURES = {}
VALUES = {}

# ---- example data: replace with the report's own. Scores are 0-10 per KPI, each backed by a line of evidence in the notes.
KPIS = [("Task performance", 0.20), ("Efficiency", 0.15), ("Quality & verification", 0.15), ("Long-horizon work", 0.10),
        ("Safety & control", 0.15), ("Extensibility", 0.15), ("UX & surfaces", 0.10)]
TECH = {
    "Product A": [9, 7, 9, 9, 8.5, 8, 9], "Product B": [9, 8, 8.5, 8.5, 9, 8.5, 9],
    "Product C": [7, 8, 7, 6.5, 6, 9, 7], "Product D": [6.5, 7.5, 6.5, 6, 5, 8.5, 6],
    "Ours today": [5.5, 6, 7.5, 6.5, 4, 7, 7.5], "Ours target": [7, 8.5, 8.5, 8, 7.5, 8.5, 8.5],
}
CONF = {"Product A": "High", "Product B": "High", "Product C": "Medium", "Product D": "Low", "Ours today": "Medium", "Ours target": "Projection"}
REC_KPIS = [("Scale", 0.4), ("Momentum", 0.2), ("Sentiment", 0.2), ("Ecosystem", 0.2)]
RECEPTION = {"Product A": [9.5, 7, 7, 9], "Product B": [9, 9, 8, 8.5], "Product C": [7, 8.5, 8, 8], "Product D": [5, 6, 7, 5]}
TW, RW = [k[1] for k in KPIS], [k[1] for k in REC_KPIS]
VALUES.update({"ours_today": score(TECH["Ours today"], TW), "ours_target": score(TECH["Ours target"], TW)})


def diagram_example():
    b = [box(0, 0, 200, 58, "Desktop app", ["Electron and React interface"]),
         box(220, 0, 200, 58, "Phone app", ["Native client over the same protocol"]),
         box(440, 0, 220, 58, "CLI and scripts", ["Command line, export and scheduled tasks"]),
         box(0, 80, 660, 50, "Local server", ["REST routes and event streams on 127.0.0.1"]),
         box(0, 152, 660, 62, "Core (in process)", ["Agent loop · context · tools · evals · memory"], fill="#ffffff", accent=BLUE),
         arrow(100, 60, 100, 78, both=True), arrow(320, 60, 320, 78, both=True), arrow(550, 60, 550, 78, both=True),
         arrow(330, 132, 330, 150, both=True), flag(652, 156, 1), flag(652, 84, 2)]
    return svg(660, 222, "".join(b), "Architecture of our product, with markers for the recommendations that change each part")


FIGURES.update({
    "usage": lambda: hbar([("Product A", 9.0, "Jul 2026"), ("Product B", 5.0, "Jun 2026"), ("Ours", 0.2, "beta")],
                          "Weekly users by product", 10, [0, 2.5, 5, 7.5, 10], vfmt=lambda v: f"{v:g}M", highlight=("Ours",)),
    "spread": lambda: ranges([("Model X", None, 55.1, 76.0, None), ("Model Y", None, 58.0, 79.8, None), ("Model Z", None, 61.2, 70.3, None)],
                             "Same model, different harness", 40, 90, [40, 50, 60, 70, 80, 90], ("Weakest setup tested", "Strongest setup tested"),
                             vfmt=lambda v: f"{v:g}%", right=lambda a, b: f"+{b - a:.1f} pts"),
    "trend": lambda: lines({"Product A": [("2026-01-15", 20), ("2026-04-01", 90), ("2026-07-01", 210), ("2026-10-30", 390)],
                            "Product B": [("2026-02-25", 5), ("2026-05-01", 80), ("2026-08-01", 160), ("2026-10-31", 259)]},
                           "GitHub stars in 2026", "2026-01-01", "2026-11-30", [0, 100, 200, 300, 400], yfmt=lambda v: f"{v}K" if v else "0",
                           end_labels={"Product A": "Product A 390K (Oct 30)", "Product B": "Product B 259K (Oct 31)"}),
    "quadrant": lambda: quadrant({n: (score(TECH[n], TW), score(RECEPTION[n], RW)) for n in RECEPTION},
                                 "Reception versus engineering", (50, 100), (40, 100), 72, 70,
                                 "Technical score (0–100, our assessment)", "Public reception & usage (0–100)",
                                 quads=("Loved, technically behind", "Leaders", "Niche or early", "Strong, under-adopted"),
                                 place={"Product C": "left", "Product A": "left"}, strip=("Ours (not public yet):", VALUES["ours_today"], VALUES["ours_target"])),
    "scorecard": lambda: ranges([(k, f"weight {round(wt * 100)}%", TECH["Ours today"][i], TECH["Ours target"][i],
                                  max(v[i] for n, v in TECH.items() if not n.startswith("Ours"))) for i, (k, wt) in enumerate(KPIS)],
                                "Our scores today and after the roadmap", 0, 10, [0, 2, 4, 6, 8, 10], ("Today", "After the P0–P1 roadmap"),
                                own=True, best_label="Best score among the products rated"),
    "architecture": diagram_example,
    "tech_table": lambda: score_table(KPIS, TECH, first="Product", extra_col="Confidence", extra=CONF, own=("Ours today", "Ours target")),
    "reception_table": lambda: score_table(REC_KPIS, RECEPTION, first="Product"),
})
