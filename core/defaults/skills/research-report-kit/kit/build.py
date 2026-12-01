"""Assemble cover.html and body.html from report.json, content/*.html, figures.py and sources.py.
Usage: python build.py 1|2 (make.py runs it). Pass 1 writes hidden page markers; pass 2 fills the contents page from pages.json.
Placeholders: {{toc}} {{sources}} {{c:key1,key2}} {{fig:name}} {{val:key}} {{n_sources}}."""
import html
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import figures as F  # noqa: E402
from sources import SOURCES  # noqa: E402

PASS = int(sys.argv[1]) if len(sys.argv) > 1 else 1
R = json.load(open(os.path.join(HERE, "report.json"), encoding="utf-8"))
pages = json.load(open(os.path.join(HERE, "pages.json"))) if PASS == 2 else {}
body = "\n".join(open(os.path.join(HERE, "content", p), encoding="utf-8").read() for p in R["parts"])
esc = html.escape


def marker(key):
    return f'<span class="pgmark">@@{key}@@</span>' if PASS == 1 else '<span class="pgmark"></span>'


# figures and computed values first, so they may carry citations
def fig(m):
    if m.group(1) not in F.FIGURES:
        raise SystemExit(f"unknown figure: {m.group(1)} (register it in FIGURES at the end of figures.py)")
    s = F.FIGURES[m.group(1)]()
    if s.startswith("<svg"):
        F.check(s, m.group(1))
    return s


body = re.sub(r"\{\{fig:([\w-]+)\}\}", fig, body)
def val(m):
    if m.group(1) not in F.VALUES:
        raise SystemExit(f"unknown value: {m.group(1)} (add it to VALUES at the end of figures.py)")
    return F.fmt(F.VALUES[m.group(1)])


body = re.sub(r"\{\{val:([^}]+)\}\}", val, body)

# h2/h3 with an id: page marker, number span, contents entry
toc = []


def head(m):
    tag, attrs, inner = m.group(1), m.group(2), m.group(3)
    hid = re.search(r'id="([^"]+)"', attrs).group(1)
    num = re.search(r'data-num="([^"]*)"', attrs)
    num = num.group(1) if num else ""
    toc.append((tag, hid, num, re.sub(r"<[^>]+>", "", inner).strip()))
    numhtml = f'<span class="hnum">{num}</span> ' if num else ""
    return f"<{tag}{attrs}>{marker(hid)}{numhtml}{inner}</{tag}>"


body = re.sub(r'<(h2|h3)(\s[^>]*\bid="[^"]+"[^>]*)>(.*?)</\1>', head, body, flags=re.S)

# recommendation cards (<h4><span class="rid">R1</span> Title ...): ids and markers for the PDF bookmarks
cards = []


def card(m):
    cid, title = m.group(1), m.group(2)
    cards.append((cid, re.sub(r"<[^>]+>", "", title).strip()))
    key = "card-" + cid.lower()
    return f'<h4 id="{key}">{marker(key)}<span class="rid">{cid}</span> {title}'


body = re.sub(r'<h4><span class="rid">([A-Z]+\d+)</span>\s*(.*?)(?=<span class="pill|</h4>)', card, body, flags=re.S)

# citations: numbered in order of first use
order = []


def cite(m):
    nums = []
    for k in [k.strip() for k in m.group(1).split(",") if k.strip()]:
        if k not in SOURCES:
            raise SystemExit(f"unknown source key: {k}")
        if k not in order:
            order.append(k)
        nums.append(order.index(k) + 1)
    return '<sup class="cite">' + ",".join(f'<a href="#src-{n}">{n}</a>' for n in nums) + "</sup>"


body = re.sub(r"\{\{c:([^}]+)\}\}", cite, body)


def toc_html():
    rows = []
    for tag, hid, num, title in toc:
        if hid == "toc" or (tag == "h3" and not num):
            continue
        rows.append(f'<a class="{"toc-h2" if tag == "h2" else "toc-h3"}" href="#{hid}"><span class="tn">{num}</span>'
                    f'<span class="tt">{esc(title)}</span><span class="tl"></span><span class="tp">{pages.get(hid, "00")}</span></a>')
    return '<nav class="toc">' + "".join(rows) + "</nav>"


def source_li(n, key):
    title, pub, date, url = SOURCES[key]
    sid = f' id="src-{n}"' if isinstance(n, int) else ""
    return (f'<li{sid}><span class="sn">{n}</span><span class="st">{esc(title)}</span> <span class="sp">{esc(pub)}, {esc(date)}.</span> '
            f'<a class="su" href="{esc(url)}">{esc(url)}</a></li>')


def sources_html():
    out = ['<ol class="sources">'] + [source_li(i, k) for i, k in enumerate(order, 1)] + ["</ol>"]
    unused = [k for k in SOURCES if k not in order]
    if unused:
        out += ['<div class="also-h">Also consulted, not cited</div><ol class="sources also">'] + [source_li("–", k) for k in unused] + ["</ol>"]
    return "".join(out)


body = body.replace("{{toc}}", toc_html()).replace("{{sources}}", sources_html()).replace("{{n_sources}}", str(len(order)))
left = re.findall(r"\{\{[^}]*\}\}", body)
if left:
    raise SystemExit(f"unreplaced placeholders: {left[:5]}")

FONTS = open(os.path.join(HERE, "fonts.css"), encoding="utf-8").read()
CSS = FONTS + open(os.path.join(HERE, "style.css"), encoding="utf-8").read()
open(os.path.join(HERE, "body.html"), "w", encoding="utf-8").write(
    f'<!doctype html><html lang="en"><head><meta charset="utf-8"><title>{esc(R["title"])}</title><style>{CSS}</style></head><body>{body}</body></html>')

# cover: dark page, serif title, ring art, three meta columns
COVER_CSS = """@page { size: A4; margin: 0; } * { box-sizing: border-box; } html, body { margin: 0; padding: 0; }
body { width: 210mm; height: 297mm; background: #0d0e10; color: #f2f0eb; position: relative; overflow: hidden;
  -webkit-print-color-adjust: exact; print-color-adjust: exact; font-family: "ReportSans", sans-serif; }
.wrap { position: absolute; left: 22mm; right: 22mm; top: 24mm; bottom: 22mm; display: flex; flex-direction: column; }
.kicker { font: 600 8.6pt "ReportSans"; letter-spacing: 0.2em; text-transform: uppercase; color: #ff9a62; }
.rule { height: 1px; background: #2a2d33; margin: 5mm 0 0; }
h1 { font: 600 49pt/1.02 "ReportSerif", serif; letter-spacing: -0.02em; margin: 15mm 0 0; color: #f6f4ef; }
.sub { font: 400 14.5pt/1.45 "ReportSans"; color: #b8bdc6; margin: 7mm 0 0; max-width: 140mm; }
.note { font: italic 400 10.5pt/1.5 "ReportSerif", serif; color: #9aa0a9; margin-top: 7mm; max-width: 150mm; }
.art { margin-top: auto; margin-bottom: 9mm; }
.meta { display: grid; grid-template-columns: 1fr 1fr 1fr; gap: 6mm; border-top: 1px solid #2a2d33; padding-top: 5mm; }
.meta .l { font: 600 7.4pt "ReportSans"; letter-spacing: 0.16em; text-transform: uppercase; color: #7d838d; }
.meta .v { font: 500 9.6pt/1.45 "ReportSans"; color: #e4e2dd; margin-top: 1.6mm; }"""
NS, n_src = "{{n_sources}}", str(len(order))
meta = "".join(f'<div><div class="l">{esc(k)}</div><div class="v">{v.replace(NS, n_src)}</div></div>' for k, v in R["cover_meta"])
open(os.path.join(HERE, "cover.html"), "w", encoding="utf-8").write(
    f'<!doctype html><html lang="en"><head><meta charset="utf-8"><title>{esc(R["title"])}</title><style>{FONTS}{COVER_CSS}</style></head>'
    f'<body><div class="wrap"><div class="kicker">{esc(R["kicker"])}</div><div class="rule"></div>'
    f'<h1>{"<br>".join(esc(x) for x in R["cover_title"])}</h1><div class="sub">{esc(R["subtitle"])}</div>'
    f'<div class="note">{esc(R["note"])}</div><div class="art">{F.cover_rings(R["cover_center"], R["cover_layers"])}</div>'
    f'<div class="meta">{meta}</div></div></body></html>')

json.dump(toc, open(os.path.join(HERE, "toc.json"), "w"))
json.dump(cards, open(os.path.join(HERE, "cards.json"), "w"))
json.dump(F.WARNINGS, open(os.path.join(HERE, "warnings.json"), "w"), indent=1)
print(f"pass {PASS}: {len(body) // 1000}K chars, {len(order)} sources cited, {len(SOURCES) - len(order)} uncited, "
      f"{len(toc)} headings, {len(cards)} cards")
