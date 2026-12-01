"""Find the body page of every hidden marker (@@id@@) in body.pdf and write pages.json for pass 2."""
import json
import os
import re

import pypdfium2 as pdfium

HERE = os.path.dirname(os.path.abspath(__file__))
pdf = pdfium.PdfDocument(os.path.join(HERE, "body.pdf"))
n = len(pdf)
pages = {}
for i in range(n):
    for key in re.findall(r"@@([A-Za-z0-9_-]+)@@", pdf[i].get_textpage().get_text_range()):
        pages.setdefault(key, i + 1)
pdf.close()  # Windows keeps open files locked, and pass 2 rewrites body.pdf
json.dump(pages, open(os.path.join(HERE, "pages.json"), "w"), indent=1)
want = [h[1] for h in json.load(open(os.path.join(HERE, "toc.json")))]
want += ["card-" + c[0].lower() for c in json.load(open(os.path.join(HERE, "cards.json")))]
missing = [k for k in want if k not in pages]
print(f"{n} body pages, {len(pages)} markers found" + (f", MISSING: {missing}" if missing else ""))
