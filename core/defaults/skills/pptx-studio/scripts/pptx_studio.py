"""Single-command orchestrator for pptx-studio inside Syph."""

from __future__ import annotations

import argparse
import sys
import tempfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

try:
    import pptx  # noqa: F401
except ImportError:
    print("ERROR: python-pptx is not installed in this Python interpreter.")
    print("Fix:   pip install python-pptx matplotlib pillow")
    raise SystemExit(2)

from validate_spec import validate_spec
from build_deck import build_presentation
from render_preview import audit_and_render


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate, build, QA-audit, and PDF-export a pptx-studio deck.")
    parser.add_argument("spec", type=Path)
    parser.add_argument("output", type=Path, nargs="?", default=None)
    parser.add_argument("--strict", action="store_true")
    parser.add_argument("--validate-only", action="store_true")
    parser.add_argument("--no-preview", action="store_true")
    parser.add_argument("--no-pdf", action="store_true")
    parser.add_argument("--pdf", type=Path, default=None)
    parser.add_argument("--previews-dir", type=Path, default=None)
    args = parser.parse_args()

    if not args.spec.exists():
        print(f"ERROR: Spec file not found: {args.spec}")
        return 1

    print(f"[1/3] Validating {args.spec} ...")
    lint = validate_spec(args.spec)
    for w in lint.warnings:
        print(f"  WARN:  {w}")
    for e in lint.errors:
        print(f"  ERROR: {e}")

    if lint.errors or (args.strict and lint.warnings):
        print(f"FAIL: Pre-flight validation failed ({len(lint.errors)} error(s), {len(lint.warnings)} warning(s)). Fix spec and re-run.")
        return 1
    print(f"  OK: Spec validated ({len(lint.warnings)} warning(s)).")

    if args.validate_only:
        return 0
    if args.output is None:
        print("ERROR: Missing output .pptx path.")
        return 1

    print(f"[2/3] Building {args.output} ...")
    out_pptx = build_presentation(args.spec, args.output)
    print(f"  OK: Built {out_pptx} ({out_pptx.stat().st_size:,} bytes)")

    pdf_out = None if args.no_pdf else (args.pdf or out_pptx.with_suffix(".pdf"))
    out_dir = None if args.no_preview else (args.previews_dir or Path(tempfile.gettempdir()) / "pptx_studio_qa" / out_pptx.stem)
    contact_sheet = None if (args.no_preview or out_dir is None) else (out_dir / "contact_sheet.png")

    print("[3/3] Running QA audit & exporting mobile-ready PDF ...")
    issues = audit_and_render(out_pptx, out_dir=out_dir, contact_sheet=contact_sheet, pdf_out=pdf_out)
    if issues:
        print(f"QA WARNINGS ({len(issues)}):")
        for item in issues:
            print(f"  - {item}")
        return 1

    print(f"DONE: {out_pptx} passed all validation and QA checks.")
    if pdf_out and pdf_out.exists():
        print(f"PDF:  {pdf_out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
