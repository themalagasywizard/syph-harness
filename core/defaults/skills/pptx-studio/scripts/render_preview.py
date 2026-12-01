"""Visual QA renderer and XML geometry/leak auditor for pptx-studio."""

from __future__ import annotations

import argparse
import io
import math
import re
import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import Dict, List, Optional, Tuple

from pptx import Presentation
from pptx.enum.shapes import MSO_SHAPE_TYPE
from pptx.enum.text import MSO_ANCHOR, PP_ALIGN

try:
    from PIL import Image, ImageDraw, ImageFont
    HAS_PIL = True
except ImportError:
    HAS_PIL = False

EMU_PER_INCH = 914400.0
RENDER_DPI = 120

LEAK_CHECKS = [
    (re.compile(r"\{\{|\}\}|\{[a-zA-Z0-9_]+\}"), "template braces"),
    (re.compile(r"\b(TODO|TBD|FIXME)\b", re.IGNORECASE), "placeholder token"),
    (re.compile(r"\ufffd|Ã©|Ã¨|â€™|â€”"), "UTF-8 mojibake"),
]

_FONT_CACHE: Dict[Tuple[str, int, bool, bool], object] = {}

WINDOWS_FONT_MAP = {
    ("segoe ui", False, False): "C:/Windows/Fonts/segoeui.ttf",
    ("segoe ui", True, False): "C:/Windows/Fonts/segoeuib.ttf",
    ("segoe ui", False, True): "C:/Windows/Fonts/segoeuii.ttf",
    ("segoe ui", True, True): "C:/Windows/Fonts/segoeuiz.ttf",
    ("georgia", False, False): "C:/Windows/Fonts/georgia.ttf",
    ("georgia", True, False): "C:/Windows/Fonts/georgiab.ttf",
    ("georgia", False, True): "C:/Windows/Fonts/georgiai.ttf",
    ("georgia", True, True): "C:/Windows/Fonts/georgiaz.ttf",
    ("arial", False, False): "C:/Windows/Fonts/arial.ttf",
    ("arial", True, False): "C:/Windows/Fonts/arialbd.ttf",
    ("consolas", False, False): "C:/Windows/Fonts/consola.ttf",
    ("consolas", True, False): "C:/Windows/Fonts/consolab.ttf",
}

LINUX_FALLBACKS = [
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
    "C:/Windows/Fonts/segoeui.ttf",
    "C:/Windows/Fonts/arial.ttf",
]


def _load_font(name: str, pt_size: float, bold: bool = False, italic: bool = False):
    px = max(9, int(round(pt_size * RENDER_DPI / 72.0)))
    key = ((name or "segoe ui").lower(), px, bold, italic)
    if key in _FONT_CACHE:
        return _FONT_CACHE[key]
    candidates = []
    exact = WINDOWS_FONT_MAP.get((key[0], bold, italic))
    if exact:
        candidates.append(exact)
    if bold:
        candidates.extend(["C:/Windows/Fonts/segoeuib.ttf", "C:/Windows/Fonts/arialbd.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"])
    candidates.extend(LINUX_FALLBACKS)
    for path_str in candidates:
        p = Path(path_str)
        if p.exists():
            font = ImageFont.truetype(str(p), px)
            _FONT_CACHE[key] = font
            return font
    font = ImageFont.load_default()
    _FONT_CACHE[key] = font
    return font


def _get_rgb_from_fill(fill) -> Optional[Tuple[int, int, int]]:
    try:
        if fill.type is None:
            return None
        fc = fill.fore_color
        if fc and fc.rgb is not None:
            r = fc.rgb
            return (r[0], r[1], r[2])
    except Exception:
        return None
    return None


def _get_rgb_from_line(line) -> Optional[Tuple[int, int, int]]:
    try:
        if line.fill.type is None:
            return None
        c = line.color.rgb
        if c is not None:
            return (c[0], c[1], c[2])
    except Exception:
        return None
    return None


def _wrap_text(draw, text: str, font, max_w: int) -> List[str]:
    lines: List[str] = []
    for raw_line in text.split("\n"):
        if not raw_line.strip():
            lines.append("")
            continue
        words = raw_line.split(" ")
        cur = ""
        for w in words:
            test = f"{cur} {w}".strip() if cur else w
            bbox = draw.textbbox((0, 0), test, font=font)
            if bbox[2] - bbox[0] <= max_w or not cur:
                cur = test
            else:
                lines.append(cur)
                cur = w
        if cur:
            lines.append(cur)
    return lines


def _draw_text_frame(draw, tf, box: Tuple[int, int, int, int], slide_idx: int, issues: List[str]) -> None:
    x0, y0, x1, y1 = box
    ml = int((tf.margin_left or 0) / EMU_PER_INCH * RENDER_DPI)
    mr = int((tf.margin_right or 0) / EMU_PER_INCH * RENDER_DPI)
    mt = int((tf.margin_top or 0) / EMU_PER_INCH * RENDER_DPI)
    mb = int((tf.margin_bottom or 0) / EMU_PER_INCH * RENDER_DPI)
    ix0, iy0, ix1, iy1 = x0 + ml, y0 + mt, max(x0 + ml + 10, x1 - mr), max(y0 + mt + 10, y1 - mb)
    inner_w, inner_h = ix1 - ix0, iy1 - iy0

    rendered_lines = []
    total_h = 0
    for p in tf.paragraphs:
        full_txt = "".join(r.text for r in p.runs)
        if not full_txt:
            continue
        r0 = p.runs[0]
        fname = r0.font.name or "Segoe UI"
        fsize = (r0.font.size.pt if r0.font.size else 12.0)
        bold = bool(r0.font.bold)
        italic = bool(r0.font.italic)
        color = (15, 23, 42)
        try:
            if r0.font.color and r0.font.color.rgb:
                c = r0.font.color.rgb
                color = (c[0], c[1], c[2])
        except Exception:
            pass
        font = _load_font(fname, fsize, bold=bold, italic=italic)
        ls = float(p.line_spacing) if isinstance(p.line_spacing, (int, float)) else 1.18
        line_h = int(round(fsize * RENDER_DPI / 72.0 * ls))
        align = p.alignment if p.alignment is not None else PP_ALIGN.LEFT
        wrapped = _wrap_text(draw, full_txt, font, inner_w) if tf.word_wrap else full_txt.split("\n")
        for ln in wrapped:
            rendered_lines.append((ln, font, color, align, line_h))
            total_h += line_h

    if not rendered_lines:
        return
    if total_h > inner_h + 14 and len(rendered_lines) > 1:
        issues.append(f"Slide {slide_idx}: possible vertical text overflow ({total_h}px > {inner_h}px) in '{rendered_lines[0][0][:45]}...'")

    valign = tf.vertical_anchor
    if valign == MSO_ANCHOR.MIDDLE:
        cy = iy0 + max(0, (inner_h - total_h) // 2)
    elif valign == MSO_ANCHOR.BOTTOM:
        cy = max(iy0, iy1 - total_h)
    else:
        cy = iy0

    for ln, font, color, align, line_h in rendered_lines:
        bbox = draw.textbbox((0, 0), ln, font=font)
        tw = bbox[2] - bbox[0]
        if align == PP_ALIGN.CENTER:
            tx = ix0 + (inner_w - tw) // 2
        elif align == PP_ALIGN.RIGHT:
            tx = ix1 - tw
        else:
            tx = ix0
        draw.text((tx, cy), ln, fill=color, font=font)
        cy += line_h


def _xml_audit_only(pptx_path: Path) -> List[str]:
    prs = Presentation(str(pptx_path))
    w_in = prs.slide_width / EMU_PER_INCH
    h_in = prs.slide_height / EMU_PER_INCH
    issues: List[str] = []
    for s_idx, slide in enumerate(prs.slides, start=1):
        for shape in slide.shapes:
            l = shape.left / EMU_PER_INCH
            t = shape.top / EMU_PER_INCH
            r = l + shape.width / EMU_PER_INCH
            b = t + shape.height / EMU_PER_INCH
            if l < -0.04 or t < -0.04 or r > w_in + 0.06 or b > h_in + 0.06:
                issues.append(f"Slide {s_idx}: shape '{shape.name}' extends outside slide bounds.")
            if shape.has_text_frame:
                txt = shape.text_frame.text
                for pat, desc in LEAK_CHECKS:
                    if pat.search(txt):
                        issues.append(f"Slide {s_idx}: detected {desc} in '{txt[:50]}'")
            if shape.has_table:
                for row in shape.table.rows:
                    for cell in row.cells:
                        txt = cell.text_frame.text
                        for pat, desc in LEAK_CHECKS:
                            if pat.search(txt):
                                issues.append(f"Slide {s_idx}: detected {desc} in table cell '{txt[:50]}'")
    return issues


def _render_pptx_with_pillow(pptx_path: Path, out_dir: Optional[Path]) -> Tuple[List[Path], List[str], List[object]]:
    prs = Presentation(str(pptx_path))
    w_px = int(round((prs.slide_width / EMU_PER_INCH) * RENDER_DPI))
    h_px = int(round((prs.slide_height / EMU_PER_INCH) * RENDER_DPI))
    if out_dir is not None:
        out_dir.mkdir(parents=True, exist_ok=True)
    png_paths: List[Path] = []
    images: List[object] = []
    issues: List[str] = []

    for s_idx, slide in enumerate(prs.slides, start=1):
        bg_rgb = _get_rgb_from_fill(slide.background.fill) or (255, 255, 255)
        img = Image.new("RGB", (w_px, h_px), bg_rgb)
        draw = ImageDraw.Draw(img)

        for shape in slide.shapes:
            x0 = int(round((shape.left / EMU_PER_INCH) * RENDER_DPI))
            y0 = int(round((shape.top / EMU_PER_INCH) * RENDER_DPI))
            sw = int(round((shape.width / EMU_PER_INCH) * RENDER_DPI))
            sh = int(round((shape.height / EMU_PER_INCH) * RENDER_DPI))
            x1, y1 = x0 + sw, y0 + sh

            if x0 < -4 or y0 < -4 or x1 > w_px + 8 or y1 > h_px + 8:
                issues.append(f"Slide {s_idx}: shape '{shape.name}' extends outside slide bounds.")

            if shape.shape_type == MSO_SHAPE_TYPE.PICTURE:
                try:
                    pic = Image.open(io.BytesIO(shape.image.blob)).convert("RGBA")
                    pic = pic.resize((max(1, sw), max(1, sh)), Image.Resampling.LANCZOS)
                    img.paste(pic, (x0, y0), pic)
                except Exception as exc:
                    issues.append(f"Slide {s_idx}: failed to render image '{shape.name}': {exc}")
                continue

            if shape.has_table:
                tbl = shape.table
                col_xs = [x0]
                for col in tbl.columns:
                    col_xs.append(col_xs[-1] + int(round((col.width / EMU_PER_INCH) * RENDER_DPI)))
                row_h = sh / max(len(tbl.rows), 1)
                for r_i, row in enumerate(tbl.rows):
                    ry0, ry1 = int(round(y0 + r_i * row_h)), int(round(y0 + (r_i + 1) * row_h))
                    for c_i, cell in enumerate(row.cells):
                        cx0, cx1 = col_xs[c_i], col_xs[c_i + 1]
                        cfill = _get_rgb_from_fill(cell.fill) or (255, 255, 255)
                        draw.rectangle([cx0, ry0, cx1, ry1], fill=cfill)
                        draw.line([(cx0, ry1), (cx1, ry1)], fill=(220, 226, 236), width=1)
                        _draw_text_frame(draw, cell.text_frame, (cx0, ry0, cx1, ry1), s_idx, issues)
                        for pat, desc in LEAK_CHECKS:
                            if pat.search(cell.text_frame.text):
                                issues.append(f"Slide {s_idx}: detected {desc} in table cell '{cell.text_frame.text[:50]}'")
                continue

            fill_rgb = _get_rgb_from_fill(shape.fill) if hasattr(shape, "fill") else None
            line_rgb = _get_rgb_from_line(shape.line) if hasattr(shape, "line") else None
            if fill_rgb or line_rgb:
                is_oval = False
                is_rounded = False
                try:
                    is_oval = (shape.auto_shape_type == 9)
                    is_rounded = (shape.auto_shape_type == 5)
                except Exception:
                    pass
                if is_oval:
                    draw.ellipse([x0, y0, x1, y1], fill=fill_rgb, outline=line_rgb, width=2 if line_rgb else 0)
                elif is_rounded:
                    adj = float(shape.adjustments[0]) if len(shape.adjustments) > 0 else 0.05
                    rad = max(4, int(round(min(sw, sh) * min(adj, 0.48))))
                    draw.rounded_rectangle([x0, y0, x1, y1], radius=rad, fill=fill_rgb, outline=line_rgb, width=1 if line_rgb else 0)
                else:
                    draw.rectangle([x0, y0, x1, y1], fill=fill_rgb, outline=line_rgb, width=1 if line_rgb else 0)

            if shape.has_text_frame:
                _draw_text_frame(draw, shape.text_frame, (x0, y0, x1, y1), s_idx, issues)
                for pat, desc in LEAK_CHECKS:
                    if pat.search(shape.text_frame.text):
                        issues.append(f"Slide {s_idx}: detected {desc} in '{shape.text_frame.text[:50]}'")

        images.append(img)
        if out_dir is not None:
            out_png = out_dir / f"slide_{s_idx:02d}.png"
            img.save(str(out_png), "PNG")
            png_paths.append(out_png)

    return png_paths, issues, images


def export_pdf_from_images(images: List[object], pdf_path: Path, dpi: float = float(RENDER_DPI)) -> Path:
    if not images:
        raise ValueError("No slide images available to export PDF.")
    pdf_path.parent.mkdir(parents=True, exist_ok=True)
    rgb_pages = [im.convert("RGB") for im in images]
    rgb_pages[0].save(str(pdf_path), "PDF", resolution=dpi, save_all=True, append_images=rgb_pages[1:])
    return pdf_path


def _render_pptx_with_libreoffice(pptx_path: Path, out_dir: Path) -> Optional[List[Path]]:
    soffice = shutil.which("soffice")
    pdftoppm = shutil.which("pdftoppm")
    if not soffice or not pdftoppm:
        return None
    out_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        subprocess.run([soffice, "--headless", "--convert-to", "pdf", "--outdir", str(tmp_path), str(pptx_path)], check=True, capture_output=True)
        pdf_path = tmp_path / f"{pptx_path.stem}.pdf"
        if not pdf_path.exists():
            return None
        subprocess.run([pdftoppm, "-png", "-r", "150", str(pdf_path), str(out_dir / "slide")], check=True, capture_output=True)
    return sorted(out_dir.glob("slide*.png"))


def build_contact_sheet(slide_pngs: List[Path], out_path: Path, cols: int = 2) -> Path:
    thumbs = [Image.open(p).convert("RGB").resize((800, 450), Image.Resampling.LANCZOS) for p in slide_pngs]
    rows = math.ceil(len(thumbs) / cols)
    pad = 24
    sheet = Image.new("RGB", (cols * 800 + (cols + 1) * pad, rows * 450 + (rows + 1) * pad), (24, 30, 41))
    draw = ImageDraw.Draw(sheet)
    for idx, im in enumerate(thumbs):
        r, c = divmod(idx, cols)
        x, y = pad + c * (800 + pad), pad + r * (450 + pad)
        draw.rectangle([x - 2, y - 2, x + 802, y + 452], outline=(71, 85, 105), width=2)
        sheet.paste(im, (x, y))
    out_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(str(out_path), "PNG")
    return out_path


def audit_and_render(
    pptx_path: Path,
    out_dir: Optional[Path] = None,
    contact_sheet: Optional[Path] = None,
    pdf_out: Optional[Path] = None,
    force_pillow: bool = False,
) -> List[str]:
    if not HAS_PIL:
        issues = _xml_audit_only(pptx_path)
        print("  Note: Pillow not installed — ran XML bounds & placeholder audit (install pillow for PNG/PDF export).")
        return issues

    pngs = None
    images: List[object] = []
    if out_dir is not None and not force_pillow:
        pngs = _render_pptx_with_libreoffice(pptx_path, out_dir)
    if pngs:
        _, issues, images = _render_pptx_with_pillow(pptx_path, None)
        mode = "LibreOffice+pdftoppm"
    else:
        pngs, issues, images = _render_pptx_with_pillow(pptx_path, out_dir)
        mode = "Pillow XML Renderer" if out_dir is not None else "Pillow Geometry Audit"

    if out_dir is not None:
        print(f"  Rendered {len(pngs)} slides via {mode} -> {out_dir}")
    if contact_sheet is not None and pngs:
        build_contact_sheet(pngs, contact_sheet, cols=2)
        print(f"  Contact sheet saved -> {contact_sheet}")
    if pdf_out is not None and images:
        export_pdf_from_images(images, pdf_out)
        print(f"  Mobile/iOS PDF saved -> {pdf_out} ({pdf_out.stat().st_size:,} bytes)")
    return issues


def main() -> int:
    parser = argparse.ArgumentParser(description="Render visual previews, export PDF, and audit layout geometry for a .pptx deck.")
    parser.add_argument("pptx", type=Path)
    parser.add_argument("out_dir", type=Path)
    parser.add_argument("--contact-sheet", type=Path, default=None)
    parser.add_argument("--pdf", type=Path, default=None)
    parser.add_argument("--force-pillow", action="store_true")
    args = parser.parse_args()

    issues = audit_and_render(args.pptx, args.out_dir, args.contact_sheet, args.pdf, args.force_pillow)
    if issues:
        print(f"\nQA WARNINGS ({len(issues)}):")
        for item in issues:
            print(f"  - {item}")
        return 1
    print("\nQA PASS: Zero out-of-bounds shapes, placeholder leaks, or text-overflow warnings detected.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
