"""Build the report: fonts, two passes (page markers, then page numbers), merge, proof sheets and checks.

    python make.py --setup   once per computer: the Python packages and Playwright's Chromium
    python make.py           build, proof and check (exits with 1 until every check passes)

The same commands work on Windows, macOS and Linux (python3 on macOS and Linux, python or py on Windows).
The packages go into one virtual environment shared by every report, so the system Python stays untouched."""
import os
import subprocess
import sys
import venv

sys.stdout.reconfigure(errors="replace")  # a console that cannot show a character prints ? instead of failing
HERE = os.path.dirname(os.path.abspath(__file__))
PACKAGES = ["pypdf", "pillow", "pypdfium2", "playwright"]
# On Windows not under %LOCALAPPDATA%: the Microsoft Store Python silently redirects writes there into its own
# sandbox, so a virtual environment created there cannot start ("No pyvenv.cfg file").
BASE = (os.path.join(os.path.expanduser("~"), ".research-report-kit") if os.name == "nt" else
        os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.join(os.path.expanduser("~"), ".cache"), "research-report-kit"))
VENV = os.path.join(BASE, "venv")
VPY = os.path.join(VENV, "Scripts", "python.exe") if os.name == "nt" else os.path.join(VENV, "bin", "python")
ENV = {**os.environ, "PYTHONUTF8": "1", "PYTHONIOENCODING": "utf-8"}  # Windows consoles would choke on non-Latin text


def ready(py):
    test = "import pypdf, PIL, pypdfium2, playwright"
    return os.path.exists(py) and subprocess.run([py, "-c", test], capture_output=True).returncode == 0


def setup():
    if not os.path.exists(VPY):
        print("Creating the shared environment in", VENV)
        try:
            venv.create(VENV, with_pip=True)
        except Exception as e:  # e.g. Debian or Ubuntu without python3-venv
            sys.exit(f"Could not create a virtual environment ({e}). Install python3-venv, or install the packages "
                     f"yourself: {sys.executable} -m pip install {' '.join(PACKAGES)}, then {sys.executable} -m playwright install chromium")
    if subprocess.run([VPY, "-m", "pip", "install", "--upgrade", "--quiet", *PACKAGES]).returncode:
        sys.exit("pip could not install the packages (see above). Check the network or proxy, then run make.py --setup again.")
    if subprocess.run([VPY, "-m", "playwright", "install", "chromium"]).returncode:
        sys.exit("Playwright could not download Chromium (see above). Check the network or proxy, then run make.py --setup again.")
    print("Setup done.")


if "--setup" in sys.argv:
    setup()
py = sys.executable if ready(sys.executable) else VPY if ready(VPY) else None
if not py:
    sys.exit(f"The build needs {', '.join(PACKAGES)} and Playwright's Chromium. Run once: python \"{os.path.join(HERE, 'make.py')}\" --setup")
steps = [] if os.path.exists(os.path.join(HERE, "fonts", "Inter-Regular.ttf")) else [["fonts.py"]]
steps += [["build.py", "1"], ["render.py"], ["pages.py"], ["build.py", "2"], ["render.py"], ["merge.py"], ["proof.py"], ["checks.py"]]
for step in steps:
    if subprocess.run([py, os.path.join(HERE, step[0]), *step[1:]], cwd=HERE, env=ENV).returncode:
        if step[0] == "checks.py":
            sys.exit("The PDF is built, but the problems marked ! above need fixing. Fix them and run make.py again.")
        sys.exit(f"{step[0]} failed: fix the error above and run make.py again.")
