"""Start a report: copy the kit into a new build folder, for example

    python new_report.py reports/ai-agents-2026/build

Keep the folder named build: Syph then lists only the finished PDF in the chat, not the build files."""
import os
import shutil
import sys

sys.stdout.reconfigure(errors="replace")  # a console that cannot show a character prints ? instead of failing
KIT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "kit")
if len(sys.argv) != 2:
    sys.exit("Usage: python new_report.py <build folder>, for example reports/ai-agents-2026/build")
dest = os.path.abspath(sys.argv[1])
if os.path.isdir(dest) and os.listdir(dest):
    sys.exit(f"{dest} already has files in it. Pick a new folder, or carry on with the report that is there.")
shutil.copytree(KIT, dest, dirs_exist_ok=True, ignore=shutil.ignore_patterns(
    "__pycache__", "proof", "fonts", "*.pdf", "body.html", "cover.html", "pages.json", "toc.json", "cards.json", "warnings.json"))
make = os.path.join(dest, "make.py")
print(f"Kit copied to {dest}")
print(f'Next, once per computer: python "{make}" --setup')
print("Then fill report.json, sources.py, content/*.html and the data at the end of figures.py in that folder,")
print(f'and build with: python "{make}"')
