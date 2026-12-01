"""Automatic checks on the final PDF: figure warnings, fonts, leftovers, near-empty pages, em dashes, doubled words,
mixed spelling, bookmarks. Exits with 1 when anything needs fixing, so make.py (and a done-when check) fails."""
import html
import json
import os
import re
import sys

import pypdfium2 as pdfium
from PIL import ImageOps
from pypdf import PdfReader

HERE = os.path.dirname(os.path.abspath(__file__))
R = json.load(open(os.path.join(HERE, "report.json"), encoding="utf-8"))
pdf = os.path.normpath(os.path.join(HERE, R.get("output", "report.pdf")))
load = lambda f: json.load(open(os.path.join(HERE, f)))
problems = list(load("warnings.json")) if os.path.exists(os.path.join(HERE, "warnings.json")) else []  # from the figures
r = PdfReader(pdf)


# fonts: every font must be embedded TrueType (Chromium embeds system OTF/CFF fonts as Type 3)
def fonts_in(res, out):
    res = res.get_object() if res is not None else None
    if not res:
        return
    for f in (res["/Font"].get_object().values() if "/Font" in res else []):
        f = f.get_object()
        out[str(f.get("/BaseFont") or f.get("/Name") or "(unnamed font)")] = f
    for x in (res["/XObject"].get_object().values() if "/XObject" in res else []):
        x = x.get_object()
        if x.get("/Subtype") == "/Form":
            fonts_in(x.get("/Resources"), out)


def font_problem(f):
    sub = f.get("/Subtype")
    if sub == "/Type0":
        d = f["/DescendantFonts"][0].get_object()
        if d.get("/Subtype") != "/CIDFontType2":
            return "is not TrueType"
        desc = d.get("/FontDescriptor")
    elif sub == "/TrueType":
        desc = f.get("/FontDescriptor")
    else:  # Chromium turns system OTF fonts into Type 3: use only the families in fonts.css
        return f"is {str(sub)[1:]}, not TrueType: use only the font families from fonts.css"
    return None if desc is not None and "/FontFile2" in desc.get_object() else "is not embedded"


fonts = {}
for page in r.pages:
    fonts_in(page.get("/Resources"), fonts)
problems += [f"font: {name} {why}" for name, f in sorted(fonts.items()) if (why := font_problem(f))]

doc = pdfium.PdfDocument(pdf)
if re.search(r"\{\{|@@", "".join(doc[i].get_textpage().get_text_range() for i in range(len(doc)))):
    problems.append("placeholder or page marker visible in the PDF text")

# layout: a page under a third full is an accident, unless it is the last page of a section
toc, pages = load("toc.json"), load("pages.json")
starts = {pages[hid] for tag, hid, _, _ in toc if tag == "h2" and hid in pages}  # body page n is file index n
for i in range(1, len(doc)):
    if i + 1 in starts or i == len(doc) - 1:
        continue
    im = doc[i].render(scale=0.25, grayscale=True).to_pil()
    top, bottom = round(im.height * 19 / 297), round(im.height * (297 - 21) / 297)  # the body margins, in mm
    box = ImageOps.invert(im.crop((0, top, im.width, bottom))).point(lambda v: 255 if v > 12 else 0).getbbox()
    fill = (box[3] if box else 0) / (bottom - top)
    if fill < 1 / 3:
        problems.append(f"page {i + 1} is only {fill:.0%} full: pull the next block up, trim it, or let a figure shrink")
doc.close()

# prose checks on the built HTML, leaving out source titles, SVG text and URLs
src = open(os.path.join(HERE, "body.html"), encoding="utf-8").read()
src = re.sub(r'<ol class="sources.*?</ol>|<(style|svg)\b.*?</\1>', " ", src, flags=re.S)
text = re.sub(r"https?://\S+", " ", html.unescape(re.sub(r"<[^>]+>", " ", src)))
for pat, what in [("—", "em dash"), (r"\b([A-Za-z]+) \1\b", "doubled word")]:
    hits = [m.group(0) for m in re.finditer(pat, text)]
    if hits:
        problems.append(f"{what}: {len(hits)} (e.g. {hits[:3]})")
STEMS = (r"\b(?:organi|prioriti|optimi|recogni|reali|summari|standardi|moneti|annuali|categori|minimi|maximi|speciali|emphasi|"
         r"utili|authori|customi|normali|visuali|characteri|democrati|commoditi|seriali|initiali|centrali|synchroni|tokeni)")
uk = len(re.findall(STEMS + r"s(?:e|ed|es|ing|ation|ations)\b", text, re.I)) + len(re.findall(r"\b(?:behavi|fav|col|hon|lab)our", text, re.I))
us = len(re.findall(STEMS + r"z(?:e|ed|es|ing|ation|ations)\b", text, re.I)) + len(re.findall(r"\b(?:behavi|fav|col|hon|lab)or\b", text, re.I))
if uk and us:
    problems.append(f"mixed spelling: {uk} British and {us} American forms; keep one convention (source titles keep theirs)")

titles = []
def walk(items):
    for it in items:
        walk(it) if isinstance(it, list) else titles.append(it.title)
walk(r.outline)
dups = [t for t in titles if re.match(r"^(\S+)\1", t)]
if dups:
    problems.append(f"bookmark text duplicated: {dups[:3]}")

print(f"{pdf}: {len(r.pages)} pages, {len(titles)} bookmarks")
print("\n".join("  ! " + p for p in problems) if problems else "  all checks passed")
sys.exit(1 if problems else 0)
