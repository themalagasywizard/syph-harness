"""Pre-flight linter and quality gate for pptx-studio JSON specifications."""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any, Dict, List

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from themes import THEMES

VALID_LAYOUTS = {
    "cover",
    "section_divider",
    "executive_summary",
    "kpi_dashboard",
    "news_briefing_grid",
    "chart_and_insights",
    "two_charts",
    "two_column_comparison",
    "timeline_roadmap",
    "data_table",
    "spotlight_quote",
    "funnel_or_process",
    "matrix_2x2",
    "closing_takeaways",
}

VALID_CHART_TYPES = {"hbar", "bar", "grouped_bar", "line", "area", "donut", "funnel"}

LAZY_TITLE_EXACT = {
    "overview",
    "summary",
    "executive summary",
    "introduction",
    "agenda",
    "key metrics",
    "kpis",
    "news",
    "ai news",
    "updates",
    "results",
    "data",
    "comparison",
    "timeline",
    "roadmap",
    "conclusion",
    "next steps",
    "takeaways",
}

LEAK_PATTERNS = [
    (re.compile(r"\{\{|\}\}|\{[a-zA-Z0-9_]+\}"), "template placeholder braces"),
    (re.compile(r"\b(TODO|TBD|FIXME|LOREM IPSUM)\b", re.IGNORECASE), "unfinished placeholder text"),
    (re.compile(r"\ufffd|Ã©|Ã¨|Ã |â€™|â€”"), "UTF-8 encoding mojibake"),
]


class LintResult:
    def __init__(self) -> None:
        self.errors: List[str] = []
        self.warnings: List[str] = []

    def error(self, msg: str) -> None:
        self.errors.append(msg)

    def warn(self, msg: str) -> None:
        self.warnings.append(msg)


def _scan_leaks(res: LintResult, obj: Any, loc: str) -> None:
    if isinstance(obj, str):
        for pat, desc in LEAK_PATTERNS:
            if pat.search(obj):
                res.error(f"{loc}: detected {desc} in '{obj[:60]}'")
    elif isinstance(obj, list):
        for idx, item in enumerate(obj):
            _scan_leaks(res, item, f"{loc}[{idx}]")
    elif isinstance(obj, dict):
        for k, v in obj.items():
            if k == "speaker_notes":
                continue
            _scan_leaks(res, v, f"{loc}.{k}")


def _check_len(res: LintResult, slide_idx: int, field: str, text: Any, max_chars: int, is_error: bool = False) -> None:
    if text is None:
        return
    s = str(text)
    if len(s) > max_chars:
        msg = f"Slide {slide_idx} [{field}]: {len(s)} chars exceeds budget of {max_chars} chars. Tighten copy."
        if is_error:
            res.error(msg)
        else:
            res.warn(msg)


def _validate_chart(res: LintResult, slide_idx: int, field: str, chart: Any) -> None:
    if not isinstance(chart, dict):
        res.error(f"Slide {slide_idx} [{field}]: must be an object.")
        return
    ctype = str(chart.get("type", "")).strip().lower()
    if ctype not in VALID_CHART_TYPES:
        res.error(f"Slide {slide_idx} [{field}.type]: invalid chart type '{ctype}'. Use one of {sorted(VALID_CHART_TYPES)}.")
        return

    labels = chart.get("labels", [])
    if not isinstance(labels, list) or len(labels) < 2:
        res.error(f"Slide {slide_idx} [{field}.labels]: provide at least 2 labels.")
        return
    if len(labels) > 10:
        res.warn(f"Slide {slide_idx} [{field}.labels]: {len(labels)} labels may crowd the axis (recommended <= 8).")

    if ctype in ("grouped_bar", "line", "area") and "series" in chart:
        series = chart.get("series", [])
        if not isinstance(series, list) or not series:
            res.error(f"Slide {slide_idx} [{field}.series]: must be a non-empty list.")
            return
        for s_idx, s in enumerate(series):
            vals = s.get("values", [])
            if len(vals) != len(labels):
                res.error(f"Slide {slide_idx} [{field}.series[{s_idx}]]: {len(vals)} values != {len(labels)} labels.")
            for v in vals:
                if not isinstance(v, (int, float)):
                    res.error(f"Slide {slide_idx} [{field}.series[{s_idx}]]: non-numeric value '{v}'.")
    else:
        vals = chart.get("values", [])
        if not isinstance(vals, list) or len(vals) != len(labels):
            res.error(f"Slide {slide_idx} [{field}.values]: must match labels length ({len(labels)}).")
        else:
            for v in vals:
                if not isinstance(v, (int, float)):
                    res.error(f"Slide {slide_idx} [{field}.values]: non-numeric value '{v}'.")


def validate_spec(spec_path: Path) -> LintResult:
    res = LintResult()
    try:
        spec = json.loads(spec_path.read_text(encoding="utf-8"))
    except Exception as exc:
        res.error(f"Invalid JSON: {exc}")
        return res

    if not isinstance(spec, dict):
        res.error("Top-level JSON must be an object with 'meta' and 'slides'.")
        return res

    _scan_leaks(res, spec, "spec")

    meta = spec.get("meta")
    if not isinstance(meta, dict):
        res.error("Missing required 'meta' object.")
    else:
        theme = meta.get("theme", "obsidian_editorial")
        if theme not in THEMES:
            res.error(f"meta.theme '{theme}' is invalid. Valid themes: {', '.join(sorted(THEMES.keys()))}")
        if not meta.get("title"):
            res.warn("meta.title is empty; used in slide footers and cover fallback.")

    slides = spec.get("slides")
    if not isinstance(slides, list) or not slides:
        res.error("Missing non-empty 'slides' array.")
        return res

    if slides[0].get("layout") != "cover":
        res.warn("Slide 1 is not layout 'cover'. Executive decks should open with a cover slide.")
    if len(slides) >= 4 and slides[-1].get("layout") != "closing_takeaways":
        res.warn("Final slide is not 'closing_takeaways'. Consider closing with clear next steps / watchlist.")

    prev_content_layout = None
    has_data_visual = False

    for idx, s in enumerate(slides, start=1):
        if not isinstance(s, dict):
            res.error(f"Slide {idx}: must be an object.")
            continue
        layout = str(s.get("layout", "")).strip().lower()
        if layout not in VALID_LAYOUTS:
            res.error(f"Slide {idx}: unknown layout '{layout}'. Valid layouts: {', '.join(sorted(VALID_LAYOUTS))}")
            continue

        title = str(s.get("title", "")).strip()
        if not title:
            res.error(f"Slide {idx}: missing required 'title'.")
        else:
            if layout in ("cover", "section_divider"):
                _check_len(res, idx, "title", title, 64)
            else:
                _check_len(res, idx, "title", title, 108, is_error=True)
                if title.lower() in LAZY_TITLE_EXACT or (len(title.split()) <= 2 and layout != "closing_takeaways"):
                    res.warn(f"Slide {idx} [title]: '{title}' looks like a generic topic label. Rewrite as an Action Title stating the insight/takeaway.")

        _check_len(res, idx, "subtitle", s.get("subtitle"), 145)

        if layout not in ("cover", "section_divider", "closing_takeaways"):
            if layout == prev_content_layout:
                res.warn(f"Slide {idx}: consecutive '{layout}' layout. Vary layouts between adjacent slides.")
            prev_content_layout = layout

        if layout in ("kpi_dashboard", "chart_and_insights", "two_charts", "data_table", "funnel_or_process"):
            has_data_visual = True

        if layout == "executive_summary":
            lead = s.get("lead")
            pillars = s.get("pillars", [])
            if not isinstance(lead, dict):
                res.error(f"Slide {idx} [lead]: required object for executive_summary.")
            else:
                _check_len(res, idx, "lead.headline", lead.get("headline"), 90)
                _check_len(res, idx, "lead.body", lead.get("body"), 240)
            if not isinstance(pillars, list) or not (2 <= len(pillars) <= 4):
                res.error(f"Slide {idx} [pillars]: provide 2 to 4 pillar objects.")
            else:
                for p_i, p in enumerate(pillars, 1):
                    _check_len(res, idx, f"pillars[{p_i}].headline", p.get("headline"), 75)
                    _check_len(res, idx, f"pillars[{p_i}].body", p.get("body"), 185)

        elif layout == "kpi_dashboard":
            kpis = s.get("kpis", [])
            if not isinstance(kpis, list) or not (2 <= len(kpis) <= 4):
                res.error(f"Slide {idx} [kpis]: provide 2 to 4 KPI cards.")
            else:
                for k_i, k in enumerate(kpis, 1):
                    if not k.get("label") or k.get("value") is None:
                        res.error(f"Slide {idx} [kpis[{k_i}]]: requires 'label' and 'value'.")
                    _check_len(res, idx, f"kpis[{k_i}].value", k.get("value"), 16)
                    _check_len(res, idx, f"kpis[{k_i}].subtext", k.get("subtext"), 95)
            for ins_i, ins in enumerate(s.get("insights", []), 1):
                _check_len(res, idx, f"insights[{ins_i}].headline", ins.get("headline"), 72)
                _check_len(res, idx, f"insights[{ins_i}].body", ins.get("body"), 180)

        elif layout == "news_briefing_grid":
            cards = s.get("cards", [])
            if not isinstance(cards, list) or not (2 <= len(cards) <= 4):
                res.error(f"Slide {idx} [cards]: provide 2 to 4 cards.")
            else:
                max_body = 175 if len(cards) == 4 else 235
                for c_i, c in enumerate(cards, 1):
                    _check_len(res, idx, f"cards[{c_i}].headline", c.get("headline"), 78)
                    _check_len(res, idx, f"cards[{c_i}].body", c.get("body"), max_body)
                    _check_len(res, idx, f"cards[{c_i}].impact", c.get("impact"), 95)
            _check_len(res, idx, "so_what", s.get("so_what"), 185)

        elif layout == "chart_and_insights":
            _validate_chart(res, idx, "chart", s.get("chart"))
            pts = s.get("points", [])
            if not isinstance(pts, list) or not (1 <= len(pts) <= 3):
                res.error(f"Slide {idx} [points]: provide 1 to 3 analytical insight points.")
            else:
                for p_i, pt in enumerate(pts, 1):
                    if isinstance(pt, dict):
                        _check_len(res, idx, f"points[{p_i}].headline", pt.get("headline"), 62)
                        _check_len(res, idx, f"points[{p_i}].body", pt.get("body"), 155)
                    else:
                        _check_len(res, idx, f"points[{p_i}]", pt, 160)

        elif layout == "two_charts":
            _validate_chart(res, idx, "left_chart", s.get("left_chart"))
            _validate_chart(res, idx, "right_chart", s.get("right_chart"))
            _check_len(res, idx, "takeaway", s.get("takeaway"), 185)

        elif layout == "two_column_comparison":
            for side in ("left", "right"):
                col = s.get(side)
                if not isinstance(col, dict) or not col.get("items"):
                    res.error(f"Slide {idx} [{side}]: requires object with 'title' and 'items'.")
                elif len(col["items"]) > 4:
                    res.warn(f"Slide {idx} [{side}.items]: >4 items will crowd the column; trim to 3-4.")
            _check_len(res, idx, "verdict", s.get("verdict"), 185)

        elif layout == "timeline_roadmap":
            ms = s.get("milestones", [])
            if not isinstance(ms, list) or not (3 <= len(ms) <= 5):
                res.error(f"Slide {idx} [milestones]: provide 3 to 5 milestones.")
            else:
                for m_i, m in enumerate(ms, 1):
                    _check_len(res, idx, f"milestones[{m_i}].headline", m.get("headline"), 56)
                    _check_len(res, idx, f"milestones[{m_i}].body", m.get("body"), 165)

        elif layout == "data_table":
            headers = s.get("headers", [])
            rows = s.get("rows", [])
            if not headers or not rows:
                res.error(f"Slide {idx}: data_table requires non-empty 'headers' and 'rows'.")
            if len(headers) > 7:
                res.warn(f"Slide {idx}: {len(headers)} columns is dense; aim for 4-6 columns.")
            if len(rows) > 7:
                res.warn(f"Slide {idx}: {len(rows)} rows is dense; aim for <= 6 rows.")

        elif layout == "spotlight_quote":
            if not s.get("quote"):
                res.error(f"Slide {idx} [quote]: required for spotlight_quote.")
            _check_len(res, idx, "quote", s.get("quote"), 240)

        elif layout == "funnel_or_process":
            stages = s.get("stages", [])
            if not isinstance(stages, list) or not (3 <= len(stages) <= 5):
                res.error(f"Slide {idx} [stages]: provide 3 to 5 stages.")

        elif layout == "matrix_2x2":
            quads = s.get("quadrants", [])
            if not isinstance(quads, list) or len(quads) != 4:
                res.error(f"Slide {idx} [quadrants]: provide exactly 4 quadrants.")

        elif layout == "closing_takeaways":
            acts = s.get("actions", [])
            if not isinstance(acts, list) or not (2 <= len(acts) <= 3):
                res.error(f"Slide {idx} [actions]: provide 2 to 3 action cards.")

    if len(slides) >= 5 and not has_data_visual:
        res.warn("Deck has 5+ slides but zero quantitative visuals (kpi_dashboard, chart_and_insights, data_table, or funnel_or_process).")

    return res


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate a pptx-studio deck JSON specification.")
    parser.add_argument("spec", type=Path, help="Path to JSON spec file")
    parser.add_argument("--strict", action="store_true", help="Treat warnings as errors")
    args = parser.parse_args()

    result = validate_spec(args.spec)
    for w in result.warnings:
        print(f"WARN:  {w}")
    for e in result.errors:
        print(f"ERROR: {e}")

    if result.errors or (args.strict and result.warnings):
        print(f"\nFAIL: {len(result.errors)} error(s), {len(result.warnings)} warning(s).")
        return 1

    print(f"\nOK: Validation passed ({len(result.warnings)} warning(s)).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
