"""Put the report fonts in fonts/ as static TTFs: Inter 4.1 from GitHub, Source Serif 4 and JetBrains Mono from Google Fonts.
They are downloaded once per computer into a shared cache, then copied into each report."""
import io
import os
import re
import shutil
import urllib.request
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "fonts")
# The same shared folder as make.py uses (see there for why it is not under %LOCALAPPDATA% on Windows).
BASE = (os.path.join(os.path.expanduser("~"), ".research-report-kit") if os.name == "nt" else
        os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.join(os.path.expanduser("~"), ".cache"), "research-report-kit"))
CACHE = os.path.join(BASE, "fonts")
INTER = ["Inter-Regular", "Inter-Italic", "Inter-Medium", "Inter-SemiBold", "Inter-SemiBoldItalic", "Inter-Bold",
         "InterDisplay-Medium", "InterDisplay-SemiBold", "InterDisplay-Bold"]
WANT = [n + ".ttf" for n in INTER] + [f"SourceSerif4-{w}.ttf" for w in ("400", "400i", "600", "600i", "700")] + ["JetBrainsMono-400.ttf", "JetBrainsMono-600.ttf"]


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": "curl/8"})  # a plain UA makes Google Fonts serve TTF
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read()


if not all(os.path.exists(os.path.join(CACHE, f)) for f in WANT):
    os.makedirs(CACHE, exist_ok=True)
    print("Downloading the fonts into", CACHE)
    inter = zipfile.ZipFile(io.BytesIO(get("https://github.com/rsms/inter/releases/download/v4.1/Inter-4.1.zip")))
    for name in INTER:
        open(os.path.join(CACHE, name + ".ttf"), "wb").write(inter.read(f"extras/ttf/{name}.ttf"))
    for family, prefix, axes in [("Source+Serif+4", "SourceSerif4", "ital,wght@0,400;0,600;0,700;1,400;1,600"),
                                 ("JetBrains+Mono", "JetBrainsMono", "wght@400;600")]:
        css = get(f"https://fonts.googleapis.com/css2?family={family}:{axes}").decode()
        for block in re.findall(r"@font-face\s*{[^}]+}", css):
            style = re.search(r"font-style:\s*(\w+)", block).group(1)
            weight = re.search(r"font-weight:\s*(\d+)", block).group(1)
            url = re.search(r"url\((https://[^)]+)\)", block).group(1)
            open(os.path.join(CACHE, f"{prefix}-{weight}{'i' if style == 'italic' else ''}.ttf"), "wb").write(get(url))
missing = [f for f in WANT if not os.path.exists(os.path.join(CACHE, f))]
if missing:
    raise SystemExit(f"fonts missing after download: {missing}")
os.makedirs(OUT, exist_ok=True)
for f in WANT:
    shutil.copyfile(os.path.join(CACHE, f), os.path.join(OUT, f))
print(f"fonts: {len(WANT)} files in {OUT}")
