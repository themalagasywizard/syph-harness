"""Proofing images in proof/. No arguments: contact sheets of 8 pages (proof/sheet-N.png) to check layout rhythm.
With page numbers (file pages, cover = 1): 100 dpi renders (proof/zoom-NN.png) to read figures and dense tables."""
import glob
import json
import os
import sys

import pypdfium2 as pdfium
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
R = json.load(open(os.path.join(HERE, "report.json"), encoding="utf-8"))
pdf = pdfium.PdfDocument(os.path.normpath(os.path.join(HERE, R.get("output", "report.pdf"))))
P = os.path.join(HERE, "proof")
os.makedirs(P, exist_ok=True)
render = lambda i, dpi: pdf[i].render(scale=dpi / 72).to_pil().convert("RGB")
if len(sys.argv) > 1:
    for n in sys.argv[1:]:
        render(int(n) - 1, 100).save(os.path.join(P, f"zoom-{int(n):02d}.png"))
    print("zoom renders in", P)
else:
    for f in glob.glob(os.path.join(P, "sheet-*.png")):
        os.remove(f)
    ims = [render(i, 45) for i in range(len(pdf))]
    w, h = ims[0].size
    for s in range(0, len(ims), 8):
        sheet = Image.new("RGB", (w * 4 + 50, h * 2 + 30), "#888")
        for i, im in enumerate(ims[s:s + 8]):
            x, y = 10 + (i % 4) * (w + 10), 10 + (i // 4) * (h + 10)
            sheet.paste(im, (x, y))
            ImageDraw.Draw(sheet).text((x + 4, y + 4), str(s + i + 1), fill="red")
        sheet.save(os.path.join(P, f"sheet-{s // 8 + 1}.png"))
    print(f"{len(ims)} pages, {(len(ims) + 7) // 8} contact sheets in {P}")
pdf.close()
