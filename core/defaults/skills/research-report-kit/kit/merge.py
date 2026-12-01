"""Merge cover.pdf and body.pdf into the final report: page labels, clean bookmarks, metadata."""
import json
import os

from pypdf import PdfReader, PdfWriter
from pypdf.constants import PageLabelStyle

HERE = os.path.dirname(os.path.abspath(__file__))
R = json.load(open(os.path.join(HERE, "report.json"), encoding="utf-8"))
load = lambda f: json.load(open(os.path.join(HERE, f)))
toc, pages, cards = load("toc.json"), load("pages.json"), load("cards.json")

w = PdfWriter()
w.append(PdfReader(os.path.join(HERE, "cover.pdf")), import_outline=False)
# Chromium's own outline repeats text for headings at page tops and keeps text-transform, so build ours from toc.json.
w.append(PdfReader(os.path.join(HERE, "body.pdf")), import_outline=False)
w.set_page_label(0, 0, prefix="Cover")
w.set_page_label(1, len(w.pages) - 1, style=PageLabelStyle.DECIMAL, start=1)
w.add_outline_item(title="Cover", page_number=0)
section = None
for tag, hid, num, title in toc:
    if hid not in pages:
        continue
    label = f"{num} {title}" if num else title
    if tag == "h2":
        section = w.add_outline_item(title=label, page_number=pages[hid])  # body page n is file page n (the cover is page 0)
    elif num:
        item = w.add_outline_item(title=label, page_number=pages[hid], parent=section)
        if hid == R.get("cards_under"):
            for cid, ctitle in cards:
                if "card-" + cid.lower() in pages:
                    w.add_outline_item(title=f"{cid} {ctitle}", page_number=pages["card-" + cid.lower()], parent=item)
m = R["pdf"]
w.add_metadata({"/Title": m["title"], "/Subject": m.get("subject", ""), "/Author": m.get("author", ""),
                "/Keywords": m.get("keywords", ""), "/Creator": "Chromium (Playwright) + pypdf"})
w.page_mode = "/UseOutlines"
out = os.path.normpath(os.path.join(HERE, R.get("output", "report.pdf")))
with open(out, "wb") as f:
    w.write(f)
print(f"{out}: {len(w.pages)} pages")
