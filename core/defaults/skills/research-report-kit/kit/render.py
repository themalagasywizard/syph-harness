"""Print cover.html and body.html to PDF with Playwright's Chromium (the CSS is tuned for Chromium; do not swap renderers)."""
import html
import json
from pathlib import Path

from playwright.sync_api import sync_playwright

HERE = Path(__file__).resolve().parent
R = json.loads((HERE / "report.json").read_text(encoding="utf-8"))
# Header and footer templates cannot use the page's web fonts, so the footer uses a system sans.
FOOTER = f"""<div style="width:100%; font-family:'Liberation Sans', Arial, sans-serif; font-size:7.2px; color:#8a9099;
  padding:0 24mm; display:flex; justify-content:space-between; letter-spacing:0.02em;">
  <span>{html.escape(R["footer"])}</span><span><span class="pageNumber"></span> / <span class="totalPages"></span></span></div>"""
JOBS = [
    ("cover.html", "cover.pdf", {"margin": {"top": "0", "bottom": "0", "left": "0", "right": "0"}, "prefer_css_page_size": True}),
    ("body.html", "body.pdf", {"margin": {"top": "19mm", "bottom": "21mm", "left": "24mm", "right": "24mm"},
                               "display_header_footer": True, "header_template": "<div></div>", "footer_template": FOOTER}),
]

with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page()
    for src, out, opts in JOBS:
        page.goto((HERE / src).as_uri(), wait_until="networkidle")
        page.evaluate("document.fonts.ready.then(() => true)")
        page.pdf(path=str(HERE / out), format="A4", print_background=True, **opts)
    browser.close()
