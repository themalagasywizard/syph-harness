"""Deterministic 16:9 executive PowerPoint builder for pptx-studio."""

from __future__ import annotations

import argparse
import json
import shutil
import sys
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from pptx import Presentation
from pptx.dml.color import RGBColor
from pptx.enum.shapes import MSO_SHAPE
from pptx.enum.text import MSO_ANCHOR, PP_ALIGN
from pptx.oxml.ns import qn
from pptx.oxml.xmlchemy import OxmlElement
from pptx.util import Inches, Pt

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from charts import place_chart
from themes import Theme, blend_hex, get_theme, rgb


SLIDE_W = 13.333
SLIDE_H = 7.5
MARGIN_X = 0.65
CONTENT_W = SLIDE_W - 2 * MARGIN_X
FOOTER_Y = 7.06
BODY_BOTTOM = 6.88


def _set_slide_bg(slide, hex_color: str) -> None:
    fill = slide.background.fill
    fill.solid()
    fill.fore_color.rgb = rgb(hex_color)


def _no_line(shape) -> None:
    shape.line.fill.background()


def _set_line(shape, hex_color: str, width_pt: float = 0.75) -> None:
    shape.line.color.rgb = rgb(hex_color)
    shape.line.width = Pt(width_pt)


def _add_rect(slide, x: float, y: float, w: float, h: float, fill_hex: Optional[str] = None, border_hex: Optional[str] = None, border_pt: float = 0.75, rounded: bool = False, radius: float = 0.04):
    shape_type = MSO_SHAPE.ROUNDED_RECTANGLE if rounded else MSO_SHAPE.RECTANGLE
    shape = slide.shapes.add_shape(shape_type, Inches(x), Inches(y), Inches(w), Inches(h))
    if rounded and len(shape.adjustments) > 0:
        shape.adjustments[0] = radius
    if fill_hex:
        shape.fill.solid()
        shape.fill.fore_color.rgb = rgb(fill_hex)
    else:
        shape.fill.background()
    if border_hex:
        _set_line(shape, border_hex, border_pt)
    else:
        _no_line(shape)
    shape.shadow.inherit = False
    return shape


def _add_oval(slide, x: float, y: float, w: float, h: float, fill_hex: str, border_hex: Optional[str] = None, border_pt: float = 1.0):
    shape = slide.shapes.add_shape(MSO_SHAPE.OVAL, Inches(x), Inches(y), Inches(w), Inches(h))
    shape.fill.solid()
    shape.fill.fore_color.rgb = rgb(fill_hex)
    if border_hex:
        _set_line(shape, border_hex, border_pt)
    else:
        _no_line(shape)
    shape.shadow.inherit = False
    return shape


def _set_text_margins(tf, left: float = 0.0, right: float = 0.0, top: float = 0.0, bottom: float = 0.0) -> None:
    tf.margin_left, tf.margin_right, tf.margin_top, tf.margin_bottom = Inches(left), Inches(right), Inches(top), Inches(bottom)


def _add_textbox(slide, x: float, y: float, w: float, h: float, text: str, font_name: str, font_size: float, color_hex: str, bold: bool = False, italic: bool = False, align: PP_ALIGN = PP_ALIGN.LEFT, valign: MSO_ANCHOR = MSO_ANCHOR.TOP, line_spacing: float = 1.15, pad: Tuple[float, float, float, float] = (0.02, 0.02, 0.01, 0.01)):
    tb = slide.shapes.add_textbox(Inches(x), Inches(y), Inches(w), Inches(h))
    tf = tb.text_frame
    tf.word_wrap = True
    tf.vertical_anchor = valign
    _set_text_margins(tf, *pad)
    p = tf.paragraphs[0]
    p.alignment = align
    p.line_spacing = line_spacing
    run = p.add_run()
    run.text = str(text)
    run.font.name, run.font.size, run.font.bold, run.font.italic, run.font.color.rgb = font_name, Pt(font_size), bold, italic, rgb(color_hex)
    return tb


def _add_pill(slide, x: float, y: float, w: float, h: float, text: str, bg_hex: str, text_hex: str, font_name: str, font_size: float = 9.0, bold: bool = True, border_hex: Optional[str] = None):
    pill = _add_rect(slide, x, y, w, h, fill_hex=bg_hex, border_hex=border_hex, border_pt=0.6, rounded=True, radius=0.45)
    tf = pill.text_frame
    tf.word_wrap = False
    tf.vertical_anchor = MSO_ANCHOR.MIDDLE
    _set_text_margins(tf, 0.08, 0.08, 0.02, 0.02)
    p = tf.paragraphs[0]
    p.alignment = PP_ALIGN.CENTER
    r = p.add_run()
    r.text, r.font.name, r.font.size, r.font.bold, r.font.color.rgb = str(text), font_name, Pt(font_size), bold, rgb(text_hex)
    return pill


def _estimate_pill_w(text: str, font_size: float = 9.0, min_w: float = 0.85, max_w: float = 3.2) -> float:
    return max(min_w, min(max_w, len(str(text)) * (font_size * 0.0086) + 0.30))


def _fit_font_size(text: str, base_pt: float, soft_chars: int, min_pt: float) -> float:
    n = len(str(text))
    if n <= soft_chars:
        return base_pt
    return max(min_pt, round(base_pt * (0.55 + 0.45 * (soft_chars / max(n, 1))), 1))


def _semantic_colors(sentiment: str, theme: Theme, on_dark: bool = False) -> Tuple[str, str]:
    s = (sentiment or "neutral").strip().lower()
    if s in ("positive", "up", "good", "green"):
        return (blend_hex(theme.positive, theme.bg_dark, 0.72), "#34D399") if on_dark else (theme.positive_bg, theme.positive)
    if s in ("negative", "down", "bad", "red", "risk"):
        return (blend_hex(theme.negative, theme.bg_dark, 0.72), "#F87171") if on_dark else (theme.negative_bg, theme.negative)
    if s in ("warning", "warn", "caution", "amber"):
        return (blend_hex(theme.warning, theme.bg_dark, 0.72), "#FBBF24") if on_dark else (theme.warning_bg, theme.warning)
    return (theme.surface_dark, theme.text_on_dark_muted) if on_dark else (theme.surface_alt, theme.text_secondary)


def _set_cell_borders(cell, border_hex: str, width_emu: int = 6350) -> None:
    """Insert table cell borders in strict ECMA-376 CT_TableCellProperties order (lnL, lnR, lnT, lnB BEFORE fills)."""
    tcPr = cell._tc.get_or_add_tcPr()
    for tag in ("a:lnL", "a:lnR", "a:lnT", "a:lnB"):
        existing = tcPr.find(qn(tag))
        if existing is not None:
            tcPr.remove(existing)
    for idx, tag in enumerate(("a:lnL", "a:lnR", "a:lnT", "a:lnB")):
        ln = OxmlElement(tag)
        if tag == "a:lnB":
            ln.set("w", str(width_emu))
            solidFill = OxmlElement("a:solidFill")
            srgbClr = OxmlElement("a:srgbClr")
            srgbClr.set("val", border_hex.lstrip("#"))
            solidFill.append(srgbClr)
            ln.append(solidFill)
        else:
            ln.append(OxmlElement("a:noFill"))
        tcPr.insert(idx, ln)


def _add_speaker_notes(slide, notes: Optional[str]) -> None:
    if notes:
        slide.notes_slide.notes_text_frame.text = str(notes)


def _draw_header_and_footer(slide, slide_data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, slide_num: int, total_slides: int, dark: bool = False) -> float:
    kicker, title, subtitle, source = slide_data.get("kicker", ""), slide_data.get("title", ""), slide_data.get("subtitle", ""), slide_data.get("source", "")
    ink_main = theme.text_on_dark if dark else theme.text_primary
    ink_muted = theme.text_on_dark_muted if dark else theme.text_muted
    rule_col = theme.border_dark if dark else theme.border
    accent_col = theme.accent_secondary if dark else theme.accent

    y_cursor = 0.34
    if kicker:
        _add_textbox(slide, MARGIN_X, y_cursor, CONTENT_W, 0.24, kicker.upper(), theme.font_body, 9.5, accent_col, bold=True)
        y_cursor += 0.25
    title_h = 0.42 if len(title) <= 68 else 0.72
    _add_textbox(slide, MARGIN_X, y_cursor, CONTENT_W, title_h, title, theme.font_heading, _fit_font_size(title, 21.5, 74, 17.5), ink_main, bold=True, line_spacing=1.12)
    y_cursor += title_h + 0.03
    if subtitle:
        _add_textbox(slide, MARGIN_X, y_cursor, CONTENT_W, 0.30, subtitle, theme.font_body, 11.0, ink_muted, line_spacing=1.15)
        y_cursor += 0.32
    _add_rect(slide, MARGIN_X, y_cursor + 0.04, CONTENT_W, 0.015, fill_hex=rule_col)
    body_top = y_cursor + 0.20

    _add_rect(slide, MARGIN_X, FOOTER_Y - 0.06, CONTENT_W, 0.012, fill_hex=rule_col)
    left_footer = f"Source: {source}" if source else meta.get("footer_note", "")
    if left_footer:
        _add_textbox(slide, MARGIN_X, FOOTER_Y, 8.8, 0.26, left_footer, theme.font_body, 8.2, ink_muted)
    deck_short = meta.get("short_title") or meta.get("title", "")
    right_txt = f"{deck_short}   |   {slide_num:02d} / {total_slides:02d}" if deck_short else f"{slide_num:02d} / {total_slides:02d}"
    _add_textbox(slide, SLIDE_W - MARGIN_X - 3.6, FOOTER_Y, 3.6, 0.26, right_txt, theme.font_body, 8.2, ink_muted, align=PP_ALIGN.RIGHT)
    return body_top


def _render_cover(slide, data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, **_) -> None:
    _set_slide_bg(slide, theme.bg_dark)
    panel_x = 8.95
    _add_rect(slide, panel_x, 0.0, SLIDE_W - panel_x, SLIDE_H, fill_hex=theme.surface_dark)
    _add_rect(slide, panel_x, 0.0, 0.05, SLIDE_H, fill_hex=theme.accent)
    _add_rect(slide, panel_x + 0.48, 0.72, 3.40, 1.80, fill_hex=blend_hex(theme.accent, theme.surface_dark, 0.80), border_hex=theme.border_dark, rounded=True, radius=0.05)
    _add_rect(slide, panel_x + 0.48, 2.78, 1.58, 1.85, fill_hex=blend_hex(theme.accent_secondary, theme.surface_dark, 0.82), border_hex=theme.border_dark, rounded=True, radius=0.05)
    _add_rect(slide, panel_x + 2.30, 2.78, 1.58, 1.85, fill_hex=blend_hex(theme.bg_dark, theme.surface_dark, 0.35), border_hex=theme.border_dark, rounded=True, radius=0.05)
    _add_rect(slide, panel_x + 0.48, 4.90, 3.40, 1.85, fill_hex=blend_hex(theme.bg_dark, theme.surface_dark, 0.45), border_hex=theme.border_dark, rounded=True, radius=0.05)

    highlights = data.get("highlights", [])
    if len(highlights) >= 1:
        h0 = highlights[0]
        _add_textbox(slide, panel_x + 0.70, 0.94, 2.95, 0.24, str(h0.get("label", "")).upper(), theme.font_body, 8.8, theme.accent_secondary, bold=True)
        _add_textbox(slide, panel_x + 0.70, 1.24, 2.95, 0.65, str(h0.get("value", "")), theme.font_heading, 28, theme.text_on_dark, bold=True)
        _add_textbox(slide, panel_x + 0.70, 1.92, 2.95, 0.45, str(h0.get("note", "")), theme.font_body, 9.5, theme.text_on_dark_muted)
    if len(highlights) >= 2:
        h1 = highlights[1]
        _add_textbox(slide, panel_x + 0.64, 2.98, 1.30, 0.24, str(h1.get("label", "")).upper(), theme.font_body, 8.0, theme.text_on_dark_muted, bold=True)
        _add_textbox(slide, panel_x + 0.64, 3.30, 1.30, 0.56, str(h1.get("value", "")), theme.font_heading, 21, theme.text_on_dark, bold=True)
        _add_textbox(slide, panel_x + 0.64, 3.92, 1.30, 0.55, str(h1.get("note", "")), theme.font_body, 8.5, theme.text_on_dark_muted)
    if len(highlights) >= 3:
        h2 = highlights[2]
        _add_textbox(slide, panel_x + 2.46, 2.98, 1.30, 0.24, str(h2.get("label", "")).upper(), theme.font_body, 8.0, theme.text_on_dark_muted, bold=True)
        _add_textbox(slide, panel_x + 2.46, 3.30, 1.30, 0.56, str(h2.get("value", "")), theme.font_heading, 21, theme.text_on_dark, bold=True)
        _add_textbox(slide, panel_x + 2.46, 3.92, 1.30, 0.55, str(h2.get("note", "")), theme.font_body, 8.5, theme.text_on_dark_muted)
    if len(highlights) >= 4:
        h3 = highlights[3]
        _add_textbox(slide, panel_x + 0.70, 5.12, 2.95, 0.24, str(h3.get("label", "")).upper(), theme.font_body, 8.8, theme.accent_secondary, bold=True)
        _add_textbox(slide, panel_x + 0.70, 5.42, 2.95, 0.56, str(h3.get("value", "")), theme.font_heading, 22, theme.text_on_dark, bold=True)
        _add_textbox(slide, panel_x + 0.70, 6.02, 2.95, 0.56, str(h3.get("note", "")), theme.font_body, 9.2, theme.text_on_dark_muted)

    eyebrow = data.get("eyebrow") or data.get("kicker") or "EXECUTIVE BRIEFING"
    _add_pill(slide, 0.78, 1.10, _estimate_pill_w(eyebrow.upper(), 9.0, 1.8, 4.2), 0.34, eyebrow.upper(), blend_hex(theme.accent, theme.bg_dark, 0.65), theme.text_on_dark, theme.font_body, 9.2, True, theme.accent)
    title = data.get("title") or meta.get("title", "Presentation Title")
    _add_textbox(slide, 0.78, 1.72, 7.70, 2.15, title, theme.font_heading, _fit_font_size(title, 38.0, 44, 28.0), theme.text_on_dark, bold=True, line_spacing=1.08)
    _add_rect(slide, 0.78, 4.02, 1.35, 0.07, fill_hex=theme.accent)
    subtitle = data.get("subtitle") or meta.get("subtitle", "")
    if subtitle:
        _add_textbox(slide, 0.78, 4.32, 7.50, 1.25, subtitle, theme.font_body, 14.5, theme.text_on_dark_muted, line_spacing=1.28)
    _add_rect(slide, 0.78, 6.18, 7.50, 0.015, fill_hex=theme.border_dark)
    meta_parts = [p for p in [data.get("date") or meta.get("date", ""), data.get("edition", ""), data.get("author") or meta.get("author", "")] if p]
    if meta_parts:
        _add_textbox(slide, 0.78, 6.36, 7.50, 0.40, "   ·   ".join(meta_parts), theme.font_body, 10.5, theme.text_on_dark_muted)


def _render_section_divider(slide, data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, **_) -> None:
    _set_slide_bg(slide, theme.bg_dark)
    _add_rect(slide, 0.0, 0.0, 0.16, SLIDE_H, fill_hex=theme.accent)
    _add_rect(slide, 9.8, 0.0, 3.533, SLIDE_H, fill_hex=theme.surface_dark)
    _add_rect(slide, 9.8, 0.0, 0.02, SLIDE_H, fill_hex=theme.border_dark)
    sec_num = str(data.get("section_number", "01")).zfill(2)
    _add_textbox(slide, 10.25, 2.15, 2.6, 2.4, sec_num, theme.font_heading, 104, blend_hex(theme.accent, theme.surface_dark, 0.45), bold=True, align=PP_ALIGN.CENTER)
    _add_textbox(slide, 0.90, 2.05, 8.2, 0.30, data.get("kicker", f"SECTION {sec_num}").upper(), theme.font_body, 11.0, theme.accent_secondary, bold=True)
    title = data.get("title", "Section Title")
    _add_textbox(slide, 0.90, 2.48, 8.3, 1.55, title, theme.font_heading, _fit_font_size(title, 34.0, 44, 25.0), theme.text_on_dark, bold=True, line_spacing=1.10)
    _add_rect(slide, 0.90, 4.22, 1.25, 0.06, fill_hex=theme.accent)
    if data.get("subtitle"):
        _add_textbox(slide, 0.90, 4.50, 8.2, 1.30, data["subtitle"], theme.font_body, 14.0, theme.text_on_dark_muted, line_spacing=1.30)


def _render_executive_summary(slide, data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, slide_num: int, total_slides: int, **_) -> None:
    _set_slide_bg(slide, theme.bg_light)
    body_top = _draw_header_and_footer(slide, data, meta, theme, slide_num, total_slides)
    body_h = BODY_BOTTOM - body_top
    left_w, gutter = 4.45, 0.32
    right_x, right_w = MARGIN_X + left_w + gutter, CONTENT_W - left_w - gutter
    _add_rect(slide, MARGIN_X, body_top, left_w, body_h, fill_hex=theme.bg_dark, rounded=True, radius=0.04)
    _add_rect(slide, MARGIN_X, body_top, left_w, 0.08, fill_hex=theme.accent)
    lead = data.get("lead", {})
    _add_textbox(slide, MARGIN_X + 0.30, body_top + 0.32, left_w - 0.60, 0.26, lead.get("tag", "BOTTOM LINE UP FRONT").upper(), theme.font_body, 9.2, theme.accent_secondary, bold=True)
    y_l = body_top + 0.68
    if lead.get("metric"):
        _add_textbox(slide, MARGIN_X + 0.30, y_l, left_w - 0.60, 0.72, str(lead["metric"]), theme.font_heading, 34, theme.text_on_dark, bold=True)
        y_l += 0.74
        if lead.get("metric_label"):
            _add_textbox(slide, MARGIN_X + 0.30, y_l, left_w - 0.60, 0.34, str(lead["metric_label"]), theme.font_body, 10.5, theme.accent_secondary, bold=True)
            y_l += 0.42
        _add_rect(slide, MARGIN_X + 0.30, y_l, left_w - 0.60, 0.015, fill_hex=theme.border_dark)
        y_l += 0.20
    if lead.get("headline"):
        _add_textbox(slide, MARGIN_X + 0.30, y_l, left_w - 0.60, 0.85, lead["headline"], theme.font_heading, 15.0, theme.text_on_dark, bold=True, line_spacing=1.18)
        y_l += 0.90
    if lead.get("body"):
        _add_textbox(slide, MARGIN_X + 0.30, y_l, left_w - 0.60, max(0.8, body_top + body_h - y_l - 0.22), lead["body"], theme.font_body, 11.2, theme.text_on_dark_muted, line_spacing=1.28)

    pillars = data.get("pillars", [])[:4]
    n = max(len(pillars), 1)
    row_gap = 0.20
    row_h = (body_h - row_gap * (n - 1)) / n
    for idx, p in enumerate(pillars):
        ry = body_top + idx * (row_h + row_gap)
        _add_rect(slide, right_x, ry, right_w, row_h, fill_hex=theme.surface, border_hex=theme.border, rounded=True, radius=0.05)
        bar_col = theme.chart_palette[idx % len(theme.chart_palette)]
        _add_rect(slide, right_x, ry + 0.14, 0.07, row_h - 0.28, fill_hex=bar_col)
        _add_textbox(slide, right_x + 0.24, ry + 0.18, 0.48, 0.38, f"0{idx + 1}", theme.font_heading, 16.0, bar_col, bold=True)
        metric_badge = p.get("badge", "")
        text_w = right_w - 0.95
        if metric_badge:
            pw = _estimate_pill_w(metric_badge, 8.8, 1.05, 2.1)
            bg_p, fg_p = _semantic_colors(p.get("sentiment", "neutral"), theme)
            _add_pill(slide, right_x + right_w - pw - 0.22, ry + 0.18, pw, 0.30, metric_badge, bg_p, fg_p, theme.font_body, 8.8, True)
            text_w = right_w - 0.95 - pw - 0.20
        hl_txt = p.get("headline", "")
        hl_pt = _fit_font_size(hl_txt, 12.6 if n == 4 else 13.4, 44, 11.0)
        hl_h = 0.32 if len(hl_txt) <= 48 else 0.44
        _add_textbox(slide, right_x + 0.78, ry + 0.14, text_w, hl_h, hl_txt, theme.font_heading, hl_pt, theme.text_primary, bold=True, line_spacing=1.08)
        _add_textbox(slide, right_x + 0.78, ry + 0.16 + hl_h + 0.04, right_w - 1.02, max(0.42, row_h - (0.24 + hl_h)), p.get("body", ""), theme.font_body, 10.0 if n == 4 else 10.6, theme.text_secondary, line_spacing=1.18)


def _render_kpi_dashboard(slide, data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, slide_num: int, total_slides: int, **_) -> None:
    _set_slide_bg(slide, theme.bg_light)
    body_top = _draw_header_and_footer(slide, data, meta, theme, slide_num, total_slides)
    body_h = BODY_BOTTOM - body_top
    kpis = data.get("kpis", [])[:4]
    n = max(len(kpis), 1)
    gap = 0.24
    card_w = (CONTENT_W - gap * (n - 1)) / n
    has_bottom = bool(data.get("insights") or data.get("callout"))
    kpi_h = 2.48 if has_bottom else min(3.4, body_h * 0.75)

    for idx, k in enumerate(kpis):
        cx = MARGIN_X + idx * (card_w + gap)
        is_hero = bool(k.get("highlight", idx == 0))
        _add_rect(slide, cx, body_top, card_w, kpi_h, fill_hex=theme.bg_dark if is_hero else theme.surface, border_hex=None if is_hero else theme.border, rounded=True, radius=0.05)
        _add_rect(slide, cx + 0.20, body_top + 0.18, 0.42, 0.06, fill_hex=theme.accent if is_hero else theme.chart_palette[idx % len(theme.chart_palette)])
        txt_main, txt_muted = (theme.text_on_dark, theme.text_on_dark_muted) if is_hero else (theme.text_primary, theme.text_muted)
        _add_textbox(slide, cx + 0.20, body_top + 0.34, card_w - 0.40, 0.30, str(k.get("label", "")).upper(), theme.font_body, 8.8, txt_muted, bold=True)
        val_str = str(k.get("value", ""))
        _add_textbox(slide, cx + 0.20, body_top + 0.70, card_w - 0.40, 0.68, val_str, theme.font_heading, _fit_font_size(val_str, 33.0, 8, 23.0), txt_main, bold=True)
        if k.get("delta"):
            bg_d, fg_d = _semantic_colors(k.get("sentiment", "neutral"), theme, on_dark=is_hero)
            _add_pill(slide, cx + 0.20, body_top + 1.44, _estimate_pill_w(k["delta"], 8.8, 0.95, card_w - 0.44), 0.30, k["delta"], bg_d, fg_d, theme.font_body, 8.8, True)
        if k.get("subtext"):
            _add_textbox(slide, cx + 0.20, body_top + 1.84, card_w - 0.40, kpi_h - 1.94, k["subtext"], theme.font_body, 9.6, txt_muted, line_spacing=1.20)

    if has_bottom:
        bot_y = body_top + kpi_h + 0.26
        bot_h = BODY_BOTTOM - bot_y
        insights = data.get("insights", [])
        if insights:
            m = min(len(insights), 3)
            igap = 0.24
            iw = (CONTENT_W - igap * (m - 1)) / m
            for idx, ins in enumerate(insights[:3]):
                ix = MARGIN_X + idx * (iw + igap)
                _add_rect(slide, ix, bot_y, iw, bot_h, fill_hex=theme.surface, border_hex=theme.border, rounded=True, radius=0.05)
                _add_textbox(slide, ix + 0.22, bot_y + 0.20, iw - 0.44, 0.24, ins.get("tag", f"TAKEAWAY 0{idx+1}").upper(), theme.font_body, 8.6, theme.accent, bold=True)
                _add_textbox(slide, ix + 0.22, bot_y + 0.46, iw - 0.44, 0.44, ins.get("headline", ""), theme.font_heading, 12.5, theme.text_primary, bold=True, line_spacing=1.14)
                _add_textbox(slide, ix + 0.22, bot_y + 0.96, iw - 0.44, max(0.5, bot_h - 1.12), ins.get("body", ""), theme.font_body, 10.2, theme.text_secondary, line_spacing=1.24)
        elif data.get("callout"):
            _add_rect(slide, MARGIN_X, bot_y, CONTENT_W, bot_h, fill_hex=theme.surface_alt, border_hex=theme.border, rounded=True, radius=0.04)
            _add_rect(slide, MARGIN_X, bot_y, 0.08, bot_h, fill_hex=theme.accent)
            _add_textbox(slide, MARGIN_X + 0.30, bot_y + 0.22, CONTENT_W - 0.60, 0.28, "KEY IMPLICATION", theme.font_body, 9.0, theme.accent, bold=True)
            _add_textbox(slide, MARGIN_X + 0.30, bot_y + 0.56, CONTENT_W - 0.60, bot_h - 0.72, data["callout"], theme.font_body, 12.5, theme.text_primary, line_spacing=1.30)


def _draw_briefing_card(slide, x: float, y: float, w: float, h: float, card: Dict[str, Any], theme: Theme, idx: int, compact: bool = False) -> None:
    _add_rect(slide, x, y, w, h, fill_hex=theme.surface, border_hex=theme.border, rounded=True, radius=0.04)
    accent = theme.chart_palette[idx % len(theme.chart_palette)]
    _add_rect(slide, x, y, w, 0.06, fill_hex=accent)
    pad = 0.22
    tag = card.get("tag", f"SIGNAL 0{idx+1}")
    pw = _estimate_pill_w(tag.upper(), 8.2, 0.90, w * 0.56)
    _add_pill(slide, x + pad, y + 0.20, pw, 0.27, tag.upper(), blend_hex(accent, "#FFFFFF", 0.86), accent, theme.font_body, 8.2, True)
    if card.get("source"):
        _add_textbox(slide, x + pad + pw + 0.10, y + 0.21, w - pad * 2 - pw - 0.10, 0.25, card["source"], theme.font_body, 8.5, theme.text_muted, align=PP_ALIGN.RIGHT)
    hl_h = 0.56 if compact else 0.72
    _add_textbox(slide, x + pad, y + 0.56, w - pad * 2, hl_h, card.get("headline", ""), theme.font_heading, 13.0 if compact else 14.2, theme.text_primary, bold=True, line_spacing=1.14)
    imp = card.get("impact", "")
    imp_h = 0.54 if (imp and not compact) else (0.40 if imp else 0.0)
    body_y = y + 0.56 + hl_h + 0.06
    _add_textbox(slide, x + pad, body_y, w - pad * 2, max(0.55, (y + h - 0.16 - imp_h) - body_y), card.get("body", ""), theme.font_body, 10.0 if compact else 10.8, theme.text_secondary, line_spacing=1.24)
    if imp:
        iy = y + h - imp_h - 0.14
        _add_rect(slide, x + pad, iy, w - pad * 2, imp_h, fill_hex=theme.surface_alt, rounded=True, radius=0.08)
        _add_textbox(slide, x + pad + 0.12, iy + 0.05, w - pad * 2 - 0.24, imp_h - 0.10, imp, theme.font_body, 9.2, theme.text_primary, bold=True, valign=MSO_ANCHOR.MIDDLE, line_spacing=1.15)


def _render_news_briefing_grid(slide, data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, slide_num: int, total_slides: int, **_) -> None:
    _set_slide_bg(slide, theme.bg_light)
    body_top = _draw_header_and_footer(slide, data, meta, theme, slide_num, total_slides)
    body_h = BODY_BOTTOM - body_top
    cards = data.get("cards", [])[:4]
    n = max(len(cards), 1)
    bottom_bar = data.get("so_what", "")
    bar_h = 0.74 if bottom_bar else 0.0
    cards_h = body_h - (bar_h + 0.22 if bottom_bar else 0.0)
    if n <= 3:
        gap = 0.26
        cw = (CONTENT_W - gap * (n - 1)) / n
        for idx, card in enumerate(cards):
            _draw_briefing_card(slide, MARGIN_X + idx * (cw + gap), body_top, cw, cards_h, card, theme, idx)
    else:
        gap_x, gap_y = 0.26, 0.22
        cw, ch = (CONTENT_W - gap_x) / 2.0, (cards_h - gap_y) / 2.0
        for idx, card in enumerate(cards[:4]):
            row, col = divmod(idx, 2)
            _draw_briefing_card(slide, MARGIN_X + col * (cw + gap_x), body_top + row * (ch + gap_y), cw, ch, card, theme, idx, compact=True)
    if bottom_bar:
        by = body_top + cards_h + 0.20
        _add_rect(slide, MARGIN_X, by, CONTENT_W, bar_h, fill_hex=theme.bg_dark, rounded=True, radius=0.06)
        _add_rect(slide, MARGIN_X, by, 0.09, bar_h, fill_hex=theme.accent_secondary)
        _add_textbox(slide, MARGIN_X + 0.26, by + 0.14, 1.55, 0.44, "WHY IT MATTERS", theme.font_body, 9.2, theme.accent_secondary, bold=True, valign=MSO_ANCHOR.MIDDLE)
        _add_textbox(slide, MARGIN_X + 1.88, by + 0.10, CONTENT_W - 2.12, bar_h - 0.20, bottom_bar, theme.font_body, 10.6, theme.text_on_dark, valign=MSO_ANCHOR.MIDDLE, line_spacing=1.18)


def _render_chart_and_insights(slide, data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, slide_num: int, total_slides: int, charts_dir: Path, **_) -> None:
    _set_slide_bg(slide, theme.bg_light)
    body_top = _draw_header_and_footer(slide, data, meta, theme, slide_num, total_slides)
    body_h = BODY_BOTTOM - body_top
    left_w, gutter = 7.45, 0.30
    right_x, right_w = MARGIN_X + left_w + gutter, CONTENT_W - left_w - gutter
    _add_rect(slide, MARGIN_X, body_top, left_w, body_h, fill_hex=theme.surface, border_hex=theme.border, rounded=True, radius=0.04)
    place_chart(slide, data.get("chart", {}), theme, MARGIN_X + 0.15, body_top + 0.14, left_w - 0.30, body_h - 0.28, charts_dir / f"slide_{slide_num:02d}_chart.png")

    y_r = body_top
    hero = data.get("hero_stat")
    if hero:
        hero_h = 1.42
        _add_rect(slide, right_x, y_r, right_w, hero_h, fill_hex=theme.bg_dark, rounded=True, radius=0.05)
        _add_rect(slide, right_x, y_r, 0.07, hero_h, fill_hex=theme.accent)
        _add_textbox(slide, right_x + 0.24, y_r + 0.18, right_w - 0.44, 0.24, str(hero.get("label", "")).upper(), theme.font_body, 8.6, theme.accent_secondary, bold=True)
        _add_textbox(slide, right_x + 0.24, y_r + 0.44, right_w - 0.44, 0.52, str(hero.get("value", "")), theme.font_heading, 26.0, theme.text_on_dark, bold=True)
        _add_textbox(slide, right_x + 0.24, y_r + 0.98, right_w - 0.44, 0.34, str(hero.get("note", "")), theme.font_body, 9.2, theme.text_on_dark_muted)
        y_r += hero_h + 0.20

    points = data.get("points", [])[:3]
    rem_h = BODY_BOTTOM - y_r
    _add_rect(slide, right_x, y_r, right_w, rem_h, fill_hex=theme.surface, border_hex=theme.border, rounded=True, radius=0.04)
    _add_textbox(slide, right_x + 0.22, y_r + 0.18, right_w - 0.44, 0.24, "KEY INSIGHTS", theme.font_body, 8.8, theme.accent, bold=True)
    if points:
        inner_top = y_r + 0.48
        slot_h = (rem_h - 0.58) / len(points)
        for idx, pt in enumerate(points):
            py = inner_top + idx * slot_h
            if idx > 0:
                _add_rect(slide, right_x + 0.22, py - 0.05, right_w - 0.44, 0.012, fill_hex=theme.border)
            if isinstance(pt, dict):
                _add_textbox(slide, right_x + 0.22, py + 0.02, right_w - 0.44, 0.30, pt.get("headline", ""), theme.font_heading, 11.4, theme.text_primary, bold=True)
                _add_textbox(slide, right_x + 0.22, py + 0.33, right_w - 0.44, max(0.40, slot_h - 0.38), pt.get("body", ""), theme.font_body, 9.6, theme.text_secondary, line_spacing=1.20)
            else:
                _add_textbox(slide, right_x + 0.22, py + 0.06, right_w - 0.44, slot_h - 0.12, f"•  {pt}", theme.font_body, 10.2, theme.text_secondary, line_spacing=1.22)


def _render_two_charts(slide, data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, slide_num: int, total_slides: int, charts_dir: Path, **_) -> None:
    _set_slide_bg(slide, theme.bg_light)
    body_top = _draw_header_and_footer(slide, data, meta, theme, slide_num, total_slides)
    body_h = BODY_BOTTOM - body_top
    takeaway = data.get("takeaway", "")
    tk_h = 0.72 if takeaway else 0.0
    chart_card_h = body_h - (tk_h + 0.22 if takeaway else 0.0)
    gap = 0.28
    cw = (CONTENT_W - gap) / 2.0
    for idx, key in enumerate(("left_chart", "right_chart")):
        cx = MARGIN_X + idx * (cw + gap)
        _add_rect(slide, cx, body_top, cw, chart_card_h, fill_hex=theme.surface, border_hex=theme.border, rounded=True, radius=0.04)
        place_chart(slide, data.get(key, {}), theme, cx + 0.12, body_top + 0.12, cw - 0.24, chart_card_h - 0.24, charts_dir / f"slide_{slide_num:02d}_{key}.png")
    if takeaway:
        ty = BODY_BOTTOM - tk_h
        _add_rect(slide, MARGIN_X, ty, CONTENT_W, tk_h, fill_hex=theme.bg_dark, rounded=True, radius=0.06)
        _add_rect(slide, MARGIN_X, ty, 0.08, tk_h, fill_hex=theme.accent_secondary)
        _add_textbox(slide, MARGIN_X + 0.26, ty + 0.12, 1.50, tk_h - 0.24, "SYNTHESIS", theme.font_body, 9.2, theme.accent_secondary, bold=True, valign=MSO_ANCHOR.MIDDLE)
        _add_textbox(slide, MARGIN_X + 1.82, ty + 0.08, CONTENT_W - 2.04, tk_h - 0.16, takeaway, theme.font_body, 10.6, theme.text_on_dark, valign=MSO_ANCHOR.MIDDLE)


def _render_two_column_comparison(slide, data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, slide_num: int, total_slides: int, **_) -> None:
    _set_slide_bg(slide, theme.bg_light)
    body_top = _draw_header_and_footer(slide, data, meta, theme, slide_num, total_slides)
    body_h = BODY_BOTTOM - body_top
    verdict = data.get("verdict", "")
    verdict_h = 0.72 if verdict else 0.0
    cols_h = body_h - (verdict_h + 0.22 if verdict else 0.0)
    gap = 0.30
    col_w = (CONTENT_W - gap) / 2.0
    for idx, (cx, col, hdr_accent) in enumerate([
        (MARGIN_X, data.get("left", {}), theme.text_secondary),
        (MARGIN_X + col_w + gap, data.get("right", {}), theme.accent),
    ]):
        is_right = idx == 1
        _add_rect(slide, cx, body_top, col_w, cols_h, fill_hex=theme.surface, border_hex=theme.accent if is_right else theme.border, border_pt=1.2 if is_right else 0.75, rounded=True, radius=0.04)
        _add_rect(slide, cx, body_top, col_w, 0.78, fill_hex=theme.bg_dark if is_right else theme.surface_alt)
        _add_rect(slide, cx, body_top, col_w, 0.06, fill_hex=theme.accent if is_right else theme.text_muted)
        _add_textbox(slide, cx + 0.26, body_top + 0.14, col_w - 0.52, 0.34, col.get("title", ""), theme.font_heading, 14.5, theme.text_on_dark if is_right else theme.text_primary, bold=True)
        if col.get("subtitle"):
            _add_textbox(slide, cx + 0.26, body_top + 0.46, col_w - 0.52, 0.26, col["subtitle"], theme.font_body, 9.4, theme.text_on_dark_muted if is_right else theme.text_muted)
        items = col.get("items", [])[:4]
        if items:
            inner_y = body_top + 0.94
            row_h = (cols_h - 1.08) / len(items)
            for j, item in enumerate(items):
                iy = inner_y + j * row_h
                if j > 0:
                    _add_rect(slide, cx + 0.26, iy - 0.06, col_w - 0.52, 0.012, fill_hex=theme.border)
                if isinstance(item, dict):
                    badge = item.get("metric", "")
                    _add_textbox(slide, cx + 0.26, iy + 0.02, col_w - (1.8 if badge else 0.52), 0.30, item.get("label", ""), theme.font_heading, 11.4, theme.text_primary, bold=True)
                    if badge:
                        _add_textbox(slide, cx + col_w - 1.55, iy + 0.02, 1.30, 0.30, badge, theme.font_heading, 11.0, hdr_accent, bold=True, align=PP_ALIGN.RIGHT)
                    _add_textbox(slide, cx + 0.26, iy + 0.33, col_w - 0.52, max(0.35, row_h - 0.40), item.get("detail", ""), theme.font_body, 9.8, theme.text_secondary, line_spacing=1.20)
                else:
                    _add_textbox(slide, cx + 0.26, iy + 0.06, col_w - 0.52, row_h - 0.14, f"•  {item}", theme.font_body, 10.4, theme.text_secondary, line_spacing=1.22)
    if verdict:
        vy = body_top + cols_h + 0.20
        _add_rect(slide, MARGIN_X, vy, CONTENT_W, verdict_h, fill_hex=theme.surface_alt, border_hex=theme.border, rounded=True, radius=0.06)
        _add_rect(slide, MARGIN_X, vy, 0.09, verdict_h, fill_hex=theme.accent)
        _add_textbox(slide, MARGIN_X + 0.24, vy + 0.12, 1.30, 0.48, "VERDICT", theme.font_body, 9.4, theme.accent, bold=True, valign=MSO_ANCHOR.MIDDLE)
        _add_textbox(slide, MARGIN_X + 1.54, vy + 0.08, CONTENT_W - 1.78, verdict_h - 0.16, verdict, theme.font_body, 10.8, theme.text_primary, valign=MSO_ANCHOR.MIDDLE, line_spacing=1.18)


def _render_timeline_roadmap(slide, data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, slide_num: int, total_slides: int, **_) -> None:
    _set_slide_bg(slide, theme.bg_light)
    body_top = _draw_header_and_footer(slide, data, meta, theme, slide_num, total_slides)
    milestones = data.get("milestones", [])[:5]
    n = max(len(milestones), 1)
    gap = 0.22
    card_w = (CONTENT_W - gap * (n - 1)) / n
    node_y = body_top + 0.54
    _add_rect(slide, MARGIN_X + card_w / 2.0, node_y + 0.16, CONTENT_W - card_w, 0.04, fill_hex=theme.border)
    callout = data.get("callout", "")
    callout_h = 0.72 if callout else 0.0
    card_top = node_y + 0.68
    card_h = BODY_BOTTOM - card_top - (callout_h + 0.20 if callout else 0.0)
    for idx, ms in enumerate(milestones):
        cx = MARGIN_X + idx * (card_w + gap)
        accent = theme.chart_palette[idx % len(theme.chart_palette)]
        date_lbl = str(ms.get("date", f"STEP {idx+1}")).upper()
        pw = min(card_w - 0.12, _estimate_pill_w(date_lbl, 8.6, 1.05))
        _add_pill(slide, cx + (card_w - pw) / 2.0, body_top + 0.06, pw, 0.28, date_lbl, blend_hex(accent, "#FFFFFF", 0.86), accent, theme.font_body, 8.4, True)
        circle = _add_oval(slide, cx + card_w / 2.0 - 0.18, node_y, 0.36, 0.36, fill_hex=accent, border_hex=theme.bg_light, border_pt=2.0)
        tf = circle.text_frame
        tf.vertical_anchor = MSO_ANCHOR.MIDDLE
        _set_text_margins(tf, 0, 0, 0, 0)
        p = tf.paragraphs[0]
        p.alignment = PP_ALIGN.CENTER
        r = p.add_run()
        r.text, r.font.name, r.font.size, r.font.bold, r.font.color.rgb = str(idx + 1), theme.font_heading, Pt(10.5), True, RGBColor(255, 255, 255)
        _add_rect(slide, cx, card_top, card_w, card_h, fill_hex=theme.surface, border_hex=theme.border, rounded=True, radius=0.04)
        _add_rect(slide, cx, card_top, card_w, 0.06, fill_hex=accent)
        _add_textbox(slide, cx + 0.18, card_top + 0.22, card_w - 0.36, 0.62, ms.get("headline", ""), theme.font_heading, 12.2, theme.text_primary, bold=True, line_spacing=1.15)
        _add_textbox(slide, cx + 0.18, card_top + 0.90, card_w - 0.36, max(0.8, card_h - 1.48), ms.get("body", ""), theme.font_body, 9.8, theme.text_secondary, line_spacing=1.24)
        if ms.get("tag"):
            _add_textbox(slide, cx + 0.18, card_top + card_h - 0.42, card_w - 0.36, 0.28, str(ms["tag"]), theme.font_body, 8.6, accent, bold=True)
    if callout:
        cy = BODY_BOTTOM - callout_h
        _add_rect(slide, MARGIN_X, cy, CONTENT_W, callout_h, fill_hex=theme.bg_dark, rounded=True, radius=0.06)
        _add_rect(slide, MARGIN_X, cy, 0.08, callout_h, fill_hex=theme.accent_secondary)
        _add_textbox(slide, MARGIN_X + 0.28, cy + 0.10, CONTENT_W - 0.56, callout_h - 0.20, callout, theme.font_body, 10.6, theme.text_on_dark, valign=MSO_ANCHOR.MIDDLE)


def _render_data_table(slide, data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, slide_num: int, total_slides: int, **_) -> None:
    _set_slide_bg(slide, theme.bg_light)
    body_top = _draw_header_and_footer(slide, data, meta, theme, slide_num, total_slides)
    body_h = BODY_BOTTOM - body_top
    headers: List[str] = list(data.get("headers", []))
    rows: List[List[str]] = list(data.get("rows", []))
    summary_row: Optional[List[str]] = data.get("summary_row")
    right_align_cols = set(data.get("right_align_cols", []))
    callout = data.get("callout", "")
    callout_h = 0.72 if callout else 0.0
    table_h = min(body_h - (callout_h + 0.24 if callout else 0.0), 0.52 + (len(rows) + (1 if summary_row else 0)) * 0.56)
    n_rows, n_cols = 1 + len(rows) + (1 if summary_row else 0), max(len(headers), 1)
    table = slide.shapes.add_table(n_rows, n_cols, Inches(MARGIN_X), Inches(body_top), Inches(CONTENT_W), Inches(table_h)).table

    col_widths = data.get("col_widths")
    if col_widths and len(col_widths) == n_cols:
        total_w = sum(col_widths)
        for c, cw in enumerate(col_widths):
            table.columns[c].width = Inches(CONTENT_W * (cw / total_w))
    else:
        first_w = CONTENT_W * (0.28 if n_cols >= 4 else 0.36)
        other_w = (CONTENT_W - first_w) / max(n_cols - 1, 1)
        table.columns[0].width = Inches(first_w)
        for c in range(1, n_cols):
            table.columns[c].width = Inches(other_w)

    for c, h_txt in enumerate(headers):
        cell = table.cell(0, c)
        cell.fill.solid()
        cell.fill.fore_color.rgb = rgb(theme.bg_dark)
        cell.vertical_anchor = MSO_ANCHOR.MIDDLE
        _set_cell_borders(cell, theme.accent, 19050)
        _set_text_margins(cell.text_frame, 0.14, 0.14, 0.08, 0.08)
        p = cell.text_frame.paragraphs[0]
        p.alignment = PP_ALIGN.RIGHT if c in right_align_cols else PP_ALIGN.LEFT
        r = p.add_run()
        r.text, r.font.name, r.font.size, r.font.bold, r.font.color.rgb = str(h_txt).upper(), theme.font_body, Pt(9.0), True, rgb(theme.text_on_dark)

    for r_idx, row_vals in enumerate(rows):
        row_bg = theme.surface if r_idx % 2 == 0 else theme.surface_alt
        for c in range(n_cols):
            val = str(row_vals[c]) if c < len(row_vals) else ""
            cell = table.cell(r_idx + 1, c)
            cell.fill.solid()
            cell.fill.fore_color.rgb = rgb(row_bg)
            cell.vertical_anchor = MSO_ANCHOR.MIDDLE
            _set_cell_borders(cell, theme.border, 6350)
            cell.text_frame.word_wrap = True
            _set_text_margins(cell.text_frame, 0.14, 0.14, 0.06, 0.06)
            p = cell.text_frame.paragraphs[0]
            p.alignment = PP_ALIGN.RIGHT if c in right_align_cols else PP_ALIGN.LEFT
            r = p.add_run()
            r.text, r.font.name, r.font.size, r.font.bold = val, theme.font_body, Pt(10.2), (c == 0)
            if val.startswith("+") and any(ch.isdigit() for ch in val):
                r.font.color.rgb, r.font.bold = rgb(theme.positive), True
            elif val.startswith("-") and any(ch.isdigit() for ch in val) and c > 0:
                r.font.color.rgb, r.font.bold = rgb(theme.negative), True
            else:
                r.font.color.rgb = rgb(theme.text_primary if c == 0 else theme.text_secondary)

    if summary_row:
        s_row_idx = len(rows) + 1
        for c in range(n_cols):
            val = str(summary_row[c]) if c < len(summary_row) else ""
            cell = table.cell(s_row_idx, c)
            cell.fill.solid()
            cell.fill.fore_color.rgb = rgb(theme.accent_soft)
            cell.vertical_anchor = MSO_ANCHOR.MIDDLE
            _set_cell_borders(cell, theme.accent, 12700)
            _set_text_margins(cell.text_frame, 0.14, 0.14, 0.08, 0.08)
            p = cell.text_frame.paragraphs[0]
            p.alignment = PP_ALIGN.RIGHT if c in right_align_cols else PP_ALIGN.LEFT
            r = p.add_run()
            r.text, r.font.name, r.font.size, r.font.bold, r.font.color.rgb = val, theme.font_body, Pt(10.5), True, rgb(theme.text_primary)

    if callout:
        cy = BODY_BOTTOM - callout_h
        _add_rect(slide, MARGIN_X, cy, CONTENT_W, callout_h, fill_hex=theme.surface, border_hex=theme.border, rounded=True, radius=0.05)
        _add_rect(slide, MARGIN_X, cy, 0.08, callout_h, fill_hex=theme.accent)
        _add_textbox(slide, MARGIN_X + 0.24, cy + 0.10, 1.50, callout_h - 0.20, "KEY SIGNAL", theme.font_body, 9.0, theme.accent, bold=True, valign=MSO_ANCHOR.MIDDLE)
        _add_textbox(slide, MARGIN_X + 1.78, cy + 0.08, CONTENT_W - 2.02, callout_h - 0.16, callout, theme.font_body, 10.6, theme.text_primary, valign=MSO_ANCHOR.MIDDLE)


def _render_spotlight_quote(slide, data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, slide_num: int, total_slides: int, **_) -> None:
    _set_slide_bg(slide, theme.bg_dark)
    body_top = _draw_header_and_footer(slide, data, meta, theme, slide_num, total_slides, dark=True)
    body_h = BODY_BOTTOM - body_top
    quote_h = body_h * 0.55
    _add_rect(slide, MARGIN_X, body_top, CONTENT_W, quote_h, fill_hex=theme.surface_dark, border_hex=theme.border_dark, rounded=True, radius=0.04)
    _add_rect(slide, MARGIN_X, body_top, 0.10, quote_h, fill_hex=theme.accent)
    quote_txt = data.get("quote", "")
    _add_textbox(slide, MARGIN_X + 0.42, body_top + 0.30, CONTENT_W - 0.84, quote_h - 0.88, f"“{quote_txt}”", theme.font_heading, _fit_font_size(quote_txt, 22.0, 150, 16.5), theme.text_on_dark, italic=True, line_spacing=1.28, valign=MSO_ANCHOR.MIDDLE)
    if data.get("attribution"):
        _add_textbox(slide, MARGIN_X + 0.42, body_top + quote_h - 0.50, CONTENT_W - 0.84, 0.32, f"—  {data['attribution']}", theme.font_body, 10.5, theme.accent_secondary, bold=True)
    cards = data.get("context_cards", [])[:3]
    if cards:
        cy = body_top + quote_h + 0.26
        ch = BODY_BOTTOM - cy
        gap = 0.24
        cw = (CONTENT_W - gap * (len(cards) - 1)) / len(cards)
        for idx, c in enumerate(cards):
            cx = MARGIN_X + idx * (cw + gap)
            _add_rect(slide, cx, cy, cw, ch, fill_hex=theme.surface_dark, border_hex=theme.border_dark, rounded=True, radius=0.04)
            _add_textbox(slide, cx + 0.22, cy + 0.18, cw - 0.44, 0.24, str(c.get("label", "")).upper(), theme.font_body, 8.6, theme.accent_secondary, bold=True)
            _add_textbox(slide, cx + 0.22, cy + 0.46, cw - 0.44, 0.48, str(c.get("value", "")), theme.font_heading, 20.0, theme.text_on_dark, bold=True)
            _add_textbox(slide, cx + 0.22, cy + 0.98, cw - 0.44, max(0.45, ch - 1.12), str(c.get("body", "")), theme.font_body, 9.6, theme.text_on_dark_muted, line_spacing=1.22)


def _render_funnel_or_process(slide, data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, slide_num: int, total_slides: int, **_) -> None:
    _set_slide_bg(slide, theme.bg_light)
    body_top = _draw_header_and_footer(slide, data, meta, theme, slide_num, total_slides)
    body_h = BODY_BOTTOM - body_top
    stages = data.get("stages", [])[:5]
    n = max(len(stages), 1)
    left_w, gutter = 7.55, 0.30
    right_x, right_w = MARGIN_X + left_w + gutter, CONTENT_W - left_w - gutter
    gap_y = 0.16
    row_h = (body_h - gap_y * (n - 1)) / n
    max_bar_w = left_w - 3.45
    for idx, st in enumerate(stages):
        ry = body_top + idx * (row_h + gap_y)
        frac = max(0.28, min(1.0, float(st.get("width_ratio", 1.0 - idx * (0.58 / max(n - 1, 1))))))
        bar_w = max_bar_w * frac
        bar_col = blend_hex(theme.accent, theme.accent_secondary, idx / max(n - 1, 1))
        _add_textbox(slide, MARGIN_X, ry + 0.06, 2.20, 0.34, st.get("name", ""), theme.font_heading, 11.4, theme.text_primary, bold=True)
        if st.get("sublabel"):
            _add_textbox(slide, MARGIN_X, ry + 0.40, 2.20, row_h - 0.46, st["sublabel"], theme.font_body, 9.0, theme.text_muted, line_spacing=1.16)
        bx = MARGIN_X + 2.32
        _add_rect(slide, bx, ry + 0.06, bar_w, row_h - 0.12, fill_hex=bar_col, rounded=True, radius=0.08)
        _add_textbox(slide, bx + 0.18, ry + 0.06, bar_w - 0.36, row_h - 0.12, str(st.get("value", "")), theme.font_heading, 15.0, "#FFFFFF", bold=True, valign=MSO_ANCHOR.MIDDLE)
        if st.get("conversion"):
            _add_textbox(slide, bx + bar_w + 0.14, ry + 0.06, max(0.85, (MARGIN_X + left_w) - (bx + bar_w + 0.14)), row_h - 0.12, st["conversion"], theme.font_body, 9.6, theme.text_secondary, bold=True, valign=MSO_ANCHOR.MIDDLE)

    _add_rect(slide, right_x, body_top, right_w, body_h, fill_hex=theme.surface, border_hex=theme.border, rounded=True, radius=0.04)
    _add_rect(slide, right_x, body_top, right_w, 0.06, fill_hex=theme.accent)
    _add_textbox(slide, right_x + 0.24, body_top + 0.22, right_w - 0.48, 0.26, data.get("panel_title", "DIAGNOSTIC & ACTIONS").upper(), theme.font_body, 9.0, theme.accent, bold=True)
    notes = data.get("notes_list", [])[:4]
    if notes:
        ny = body_top + 0.58
        nh = (body_h - 0.72) / len(notes)
        for idx, item in enumerate(notes):
            iy = ny + idx * nh
            if idx > 0:
                _add_rect(slide, right_x + 0.24, iy - 0.06, right_w - 0.48, 0.012, fill_hex=theme.border)
            if isinstance(item, dict):
                _add_textbox(slide, right_x + 0.24, iy + 0.02, right_w - 0.48, 0.30, item.get("headline", ""), theme.font_heading, 11.4, theme.text_primary, bold=True)
                _add_textbox(slide, right_x + 0.24, iy + 0.34, right_w - 0.48, max(0.35, nh - 0.42), item.get("body", ""), theme.font_body, 9.6, theme.text_secondary, line_spacing=1.20)
            else:
                _add_textbox(slide, right_x + 0.24, iy + 0.06, right_w - 0.48, nh - 0.12, f"•  {item}", theme.font_body, 10.0, theme.text_secondary, line_spacing=1.22)


def _render_matrix_2x2(slide, data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, slide_num: int, total_slides: int, **_) -> None:
    _set_slide_bg(slide, theme.bg_light)
    body_top = _draw_header_and_footer(slide, data, meta, theme, slide_num, total_slides)
    body_h = BODY_BOTTOM - body_top
    gap_x, gap_y = 0.26, 0.22
    qw, qh = (CONTENT_W - gap_x) / 2.0, (body_h - gap_y) / 2.0
    for idx, q in enumerate(data.get("quadrants", [])[:4]):
        row, col = divmod(idx, 2)
        qx, qy = MARGIN_X + col * (qw + gap_x), body_top + row * (qh + gap_y)
        accent = theme.chart_palette[idx % len(theme.chart_palette)]
        _add_rect(slide, qx, qy, qw, qh, fill_hex=theme.surface, border_hex=theme.border, rounded=True, radius=0.04)
        _add_rect(slide, qx, qy, 0.08, qh, fill_hex=accent)
        _add_textbox(slide, qx + 0.24, qy + 0.16, qw - 0.46, 0.24, q.get("tag", f"QUADRANT 0{idx+1}").upper(), theme.font_body, 8.6, accent, bold=True)
        _add_textbox(slide, qx + 0.24, qy + 0.42, qw - 0.46, 0.38, q.get("title", ""), theme.font_heading, 13.5, theme.text_primary, bold=True)
        bullets = q.get("bullets", [])[:3]
        if bullets:
            _add_textbox(slide, qx + 0.24, qy + 0.86, qw - 0.46, max(0.7, qh - 1.00), "\n".join(f"•  {b}" for b in bullets), theme.font_body, 10.2, theme.text_secondary, line_spacing=1.30)


def _render_closing_takeaways(slide, data: Dict[str, Any], meta: Dict[str, Any], theme: Theme, slide_num: int, total_slides: int, **_) -> None:
    _set_slide_bg(slide, theme.bg_dark)
    _add_rect(slide, 0.0, 0.0, SLIDE_W, 0.08, fill_hex=theme.accent)
    _add_textbox(slide, MARGIN_X, 0.56, CONTENT_W, 0.26, data.get("kicker", "ACTION PLAN & WATCHLIST").upper(), theme.font_body, 10.0, theme.accent_secondary, bold=True)
    _add_textbox(slide, MARGIN_X, 0.86, CONTENT_W, 0.72, data.get("title", "Key Takeaways & Next Steps"), theme.font_heading, 26.0, theme.text_on_dark, bold=True)
    if data.get("subtitle"):
        _add_textbox(slide, MARGIN_X, 1.56, CONTENT_W, 0.34, data["subtitle"], theme.font_body, 12.0, theme.text_on_dark_muted)

    actions = data.get("actions", [])[:3]
    n = max(len(actions), 1)
    gap = 0.28
    cw, cy, ch = (CONTENT_W - gap * (n - 1)) / n, 2.18, 3.72
    for idx, act in enumerate(actions):
        cx = MARGIN_X + idx * (cw + gap)
        accent = theme.chart_palette[idx % len(theme.chart_palette)]
        _add_rect(slide, cx, cy, cw, ch, fill_hex=theme.surface_dark, border_hex=theme.border_dark, rounded=True, radius=0.05)
        _add_rect(slide, cx, cy, cw, 0.07, fill_hex=accent)
        _add_textbox(slide, cx + 0.26, cy + 0.24, 0.80, 0.56, f"0{idx+1}", theme.font_heading, 26.0, accent, bold=True)
        if act.get("owner"):
            pw = _estimate_pill_w(act["owner"], 8.4, 0.95, cw - 1.35)
            _add_pill(slide, cx + cw - pw - 0.24, cy + 0.30, pw, 0.28, act["owner"], blend_hex(accent, theme.bg_dark, 0.70), theme.text_on_dark, theme.font_body, 8.4, True)
        _add_textbox(slide, cx + 0.26, cy + 0.92, cw - 0.52, 0.76, act.get("headline", ""), theme.font_heading, 14.5, theme.text_on_dark, bold=True, line_spacing=1.18)
        _add_textbox(slide, cx + 0.26, cy + 1.76, cw - 0.52, 1.30, act.get("body", ""), theme.font_body, 10.6, theme.text_on_dark_muted, line_spacing=1.28)
        if act.get("horizon"):
            _add_rect(slide, cx + 0.26, cy + ch - 0.56, cw - 0.52, 0.012, fill_hex=theme.border_dark)
            _add_textbox(slide, cx + 0.26, cy + ch - 0.44, cw - 0.52, 0.28, str(act["horizon"]).upper(), theme.font_body, 8.8, theme.accent_secondary, bold=True)

    _add_rect(slide, MARGIN_X, 6.26, CONTENT_W, 0.015, fill_hex=theme.border_dark)
    closing_note = data.get("closing_note") or meta.get("footer_note", "")
    if closing_note:
        _add_textbox(slide, MARGIN_X, 6.42, 8.8, 0.52, closing_note, theme.font_body, 9.5, theme.text_on_dark_muted, line_spacing=1.24)
    _add_textbox(slide, SLIDE_W - MARGIN_X - 3.0, 6.48, 3.0, 0.34, f"{slide_num:02d} / {total_slides:02d}", theme.font_body, 10.0, theme.text_on_dark_muted, align=PP_ALIGN.RIGHT)


LAYOUT_REGISTRY = {
    "cover": _render_cover,
    "section_divider": _render_section_divider,
    "executive_summary": _render_executive_summary,
    "kpi_dashboard": _render_kpi_dashboard,
    "news_briefing_grid": _render_news_briefing_grid,
    "chart_and_insights": _render_chart_and_insights,
    "two_charts": _render_two_charts,
    "two_column_comparison": _render_two_column_comparison,
    "timeline_roadmap": _render_timeline_roadmap,
    "data_table": _render_data_table,
    "spotlight_quote": _render_spotlight_quote,
    "funnel_or_process": _render_funnel_or_process,
    "matrix_2x2": _render_matrix_2x2,
    "closing_takeaways": _render_closing_takeaways,
}


def build_presentation(spec_path: Path, output_path: Path, charts_dir: Optional[Path] = None) -> Path:
    spec = json.loads(spec_path.read_text(encoding="utf-8"))
    meta = spec.get("meta", {})
    theme = get_theme(meta.get("theme", "obsidian_editorial"))
    slides_data: List[Dict[str, Any]] = spec.get("slides", [])
    if not slides_data:
        raise ValueError("Deck spec contains zero slides.")

    prs = Presentation()
    prs.slide_width = Inches(SLIDE_W)
    prs.slide_height = Inches(SLIDE_H)
    blank_layout = prs.slide_layouts[6]

    cleanup_tmp = False
    if charts_dir is None:
        charts_dir = Path(tempfile.mkdtemp(prefix="pptx_studio_charts_"))
        cleanup_tmp = True
    else:
        charts_dir.mkdir(parents=True, exist_ok=True)

    try:
        total = len(slides_data)
        for idx, sdata in enumerate(slides_data, start=1):
            layout_name = str(sdata.get("layout", "")).strip().lower()
            if layout_name not in LAYOUT_REGISTRY:
                raise ValueError(f"Slide {idx}: unknown layout '{layout_name}'.")
            slide = prs.slides.add_slide(blank_layout)
            LAYOUT_REGISTRY[layout_name](slide, sdata, meta, theme, slide_num=idx, total_slides=total, charts_dir=charts_dir)
            _add_speaker_notes(slide, sdata.get("speaker_notes"))
        output_path.parent.mkdir(parents=True, exist_ok=True)
        prs.save(str(output_path))
    finally:
        if cleanup_tmp:
            shutil.rmtree(charts_dir, ignore_errors=True)
    return output_path


def main() -> int:
    parser = argparse.ArgumentParser(description="Build an executive 16:9 .pptx deck from a validated JSON spec.")
    parser.add_argument("spec", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--charts-dir", type=Path, default=None)
    args = parser.parse_args()
    out = build_presentation(args.spec, args.output, args.charts_dir)
    print(f"OK: Built {out} ({out.stat().st_size:,} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
