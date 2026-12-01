"""Publication-grade chart engine for pptx-studio.

Uses 300-DPI transparent matplotlib charts when matplotlib is installed,
and automatically falls back to styled native PowerPoint XML charts
(python-pptx CategoryChartData) if matplotlib is absent in a minimal sandbox.
"""

from __future__ import annotations

from pathlib import Path
from typing import Any, Dict, List, Optional

from pptx.chart.data import CategoryChartData
from pptx.enum.chart import XL_CHART_TYPE, XL_LEGEND_POSITION
from pptx.util import Inches, Pt

from themes import Theme, blend_hex, rgb

try:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    import matplotlib.ticker as mticker
    import numpy as np
    HAS_MATPLOTLIB = True
except ImportError:
    HAS_MATPLOTLIB = False


def _fmt_value(val: float, prefix: str = "", suffix: str = "", decimals: Optional[int] = None) -> str:
    if decimals is not None:
        num = f"{val:,.{decimals}f}"
    else:
        if abs(val - round(val)) < 1e-6:
            num = f"{int(round(val)):,}"
        elif abs(val) >= 100:
            num = f"{val:,.1f}"
        else:
            num = f"{val:,.2f}".rstrip("0").rstrip(".")
    return f"{prefix}{num}{suffix}"


def _configure_matplotlib(theme: Theme) -> None:
    plt.rcParams.update({
        "font.family": "sans-serif",
        "font.sans-serif": [theme.font_body, "Segoe UI", "DejaVu Sans", "Arial", "Helvetica"],
        "axes.edgecolor": theme.border,
        "axes.linewidth": 0.8,
        "xtick.color": theme.text_muted,
        "ytick.color": theme.text_secondary,
        "text.color": theme.text_primary,
        "figure.facecolor": "none",
        "axes.facecolor": "none",
        "savefig.facecolor": "none",
        "savefig.transparent": True,
    })


def _clean_axes(ax, theme: Theme, grid_axis: str = "y") -> None:
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    if grid_axis == "y":
        ax.spines["left"].set_visible(False)
        ax.spines["bottom"].set_color(theme.border)
        ax.yaxis.grid(True, linestyle="-", linewidth=0.6, color=theme.border, alpha=0.85)
        ax.xaxis.grid(False)
        ax.tick_params(axis="y", length=0, pad=6, labelsize=9.5)
        ax.tick_params(axis="x", length=0, pad=8, labelsize=9.5)
    elif grid_axis == "x":
        ax.spines["bottom"].set_visible(False)
        ax.spines["left"].set_color(theme.border)
        ax.xaxis.grid(True, linestyle="-", linewidth=0.6, color=theme.border, alpha=0.85)
        ax.yaxis.grid(False)
        ax.tick_params(axis="x", length=0, pad=6, labelsize=9.5)
        ax.tick_params(axis="y", length=0, pad=8, labelsize=10)
    else:
        for side in ("left", "bottom"):
            ax.spines[side].set_visible(False)
        ax.grid(False)
    ax.set_axisbelow(True)


def render_chart_png(
    chart_spec: Dict[str, Any],
    theme: Theme,
    out_path: Path,
    width_in: float = 7.4,
    height_in: float = 4.4,
    dpi: int = 300,
) -> Path:
    _configure_matplotlib(theme)
    chart_type = str(chart_spec.get("type", "bar")).strip().lower()
    title = chart_spec.get("title", "")
    subtitle = chart_spec.get("subtitle", "")
    prefix = chart_spec.get("value_prefix", "")
    suffix = chart_spec.get("value_suffix", "")
    decimals = chart_spec.get("decimals", None)
    unit_label = chart_spec.get("unit_label", "")
    highlight_index = chart_spec.get("highlight_index", None)
    highlight_indices = set(chart_spec.get("highlight_indices", []))
    if highlight_index is not None:
        highlight_indices.add(int(highlight_index))

    fig, ax = plt.subplots(figsize=(width_in, height_in), dpi=dpi)
    top_margin = 0.84 if (title or subtitle) else 0.94

    if title:
        fig.text(0.02, 0.965, title, fontsize=12.5, fontweight="bold", color=theme.text_primary, va="top", ha="left")
    if subtitle:
        fig.text(0.02, 0.905 if title else 0.96, subtitle, fontsize=9.2, color=theme.text_muted, va="top", ha="left")

    if chart_type == "hbar":
        labels: List[str] = list(chart_spec.get("labels", []))
        values: List[float] = [float(v) for v in chart_spec.get("values", [])]
        n = len(labels)
        y = np.arange(n)[::-1]
        muted_bar = blend_hex(theme.text_muted, theme.bg_light, 0.45)
        colors = [
            theme.accent if (idx in highlight_indices) else muted_bar
            for idx in range(n)
        ] if highlight_indices else [
            theme.accent if idx == 0 else theme.chart_palette[min(idx, len(theme.chart_palette) - 1)]
            for idx in range(n)
        ]
        bars = ax.barh(y, values, height=0.58, color=colors, edgecolor="none", zorder=3)
        _clean_axes(ax, theme, grid_axis="x")
        ax.set_yticks(y)
        ax.set_yticklabels(labels, fontweight="normal", color=theme.text_primary)
        max_v = max(values) if values else 1.0
        ax.set_xlim(0, max_v * 1.24 if max_v > 0 else 1.0)
        ax.xaxis.set_major_locator(mticker.MaxNLocator(4))
        if prefix or suffix:
            axis_dec = 1 if max_v < 10 else 0
            ax.xaxis.set_major_formatter(mticker.FuncFormatter(lambda x, _: _fmt_value(x, prefix, suffix, axis_dec)))
        for bar, val, idx in zip(bars, values, range(n)):
            is_hi = (idx in highlight_indices) or (not highlight_indices and idx == 0)
            ax.text(
                bar.get_width() + max_v * 0.022,
                bar.get_y() + bar.get_height() / 2.0,
                _fmt_value(val, prefix, suffix, decimals),
                va="center",
                ha="left",
                fontsize=10.0,
                fontweight="bold" if is_hi else "semibold",
                color=theme.accent_dark if is_hi else theme.text_primary,
            )
        if unit_label:
            ax.set_xlabel(unit_label, fontsize=8.8, color=theme.text_muted, labelpad=6)
        fig.subplots_adjust(left=0.28, right=0.95, top=top_margin, bottom=0.13)

    elif chart_type == "bar":
        labels = list(chart_spec.get("labels", []))
        values = [float(v) for v in chart_spec.get("values", [])]
        n = len(labels)
        x = np.arange(n)
        muted_bar = blend_hex(theme.text_muted, theme.bg_light, 0.42)
        colors = [
            theme.accent if (idx in highlight_indices) else muted_bar
            for idx in range(n)
        ] if highlight_indices else [
            theme.accent if idx == n - 1 else blend_hex(theme.accent, theme.bg_light, 0.45)
            for idx in range(n)
        ]
        bars = ax.bar(x, values, width=0.54, color=colors, edgecolor="none", zorder=3)
        _clean_axes(ax, theme, grid_axis="y")
        ax.set_xticks(x)
        ax.set_xticklabels(labels, fontweight="normal", color=theme.text_primary)
        max_v = max(values) if values else 1.0
        ax.set_ylim(0, max_v * 1.22 if max_v > 0 else 1.0)
        ax.yaxis.set_major_locator(mticker.MaxNLocator(5))
        if prefix or suffix:
            axis_dec = 1 if max_v < 10 else 0
            ax.yaxis.set_major_formatter(mticker.FuncFormatter(lambda v, _: _fmt_value(v, prefix, suffix, axis_dec)))
        for bar, val, idx in zip(bars, values, range(n)):
            is_hi = (idx in highlight_indices) or (not highlight_indices and idx == n - 1)
            ax.text(
                bar.get_x() + bar.get_width() / 2.0,
                bar.get_height() + max_v * 0.025,
                _fmt_value(val, prefix, suffix, decimals),
                va="bottom",
                ha="center",
                fontsize=9.8,
                fontweight="bold" if is_hi else "semibold",
                color=theme.accent_dark if is_hi else theme.text_primary,
            )
        if unit_label:
            ax.set_ylabel(unit_label, fontsize=8.8, color=theme.text_muted, labelpad=6)
        fig.subplots_adjust(left=0.11, right=0.97, top=top_margin, bottom=0.14)

    elif chart_type == "grouped_bar":
        labels = list(chart_spec.get("labels", []))
        series = chart_spec.get("series", [])
        n_groups = len(labels)
        n_series = max(len(series), 1)
        x = np.arange(n_groups)
        total_w = 0.72
        bar_w = total_w / n_series
        all_vals: List[float] = [float(v) for s in series for v in s.get("values", [])]
        max_v = max(all_vals) if all_vals else 1.0

        for s_idx, s in enumerate(series):
            vals = [float(v) for v in s.get("values", [])]
            offset = (s_idx - (n_series - 1) / 2.0) * bar_w
            color = s.get("color") or theme.chart_palette[s_idx % len(theme.chart_palette)]
            bars = ax.bar(x + offset, vals, width=bar_w * 0.88, label=s.get("name", f"Series {s_idx+1}"), color=color, zorder=3)
            for bar, val in zip(bars, vals):
                ax.text(
                    bar.get_x() + bar.get_width() / 2.0,
                    bar.get_height() + max_v * 0.024,
                    _fmt_value(val, prefix, suffix, decimals),
                    va="bottom",
                    ha="center",
                    fontsize=8.6,
                    fontweight="semibold",
                    color=theme.text_primary,
                )

        _clean_axes(ax, theme, grid_axis="y")
        ax.set_xticks(x)
        ax.set_xticklabels(labels, fontweight="normal", color=theme.text_primary)
        ax.set_ylim(0, max_v * 1.28 if max_v > 0 else 1.0)
        ax.yaxis.set_major_locator(mticker.MaxNLocator(5))
        if prefix or suffix:
            axis_dec = 1 if max_v < 10 else 0
            ax.yaxis.set_major_formatter(mticker.FuncFormatter(lambda v, _: _fmt_value(v, prefix, suffix, axis_dec)))
        ax.legend(frameon=False, loc="upper left", bbox_to_anchor=(0.0, 1.08), ncol=min(n_series, 4), fontsize=9.0)
        if unit_label:
            ax.set_ylabel(unit_label, fontsize=8.8, color=theme.text_muted, labelpad=6)
        fig.subplots_adjust(left=0.11, right=0.97, top=top_margin - 0.08, bottom=0.14)

    elif chart_type in ("line", "area"):
        labels = list(chart_spec.get("labels", []))
        series = chart_spec.get("series", [])
        if not series and "values" in chart_spec:
            series = [{"name": chart_spec.get("series_name", "Value"), "values": chart_spec["values"]}]
        x = np.arange(len(labels))
        all_vals = [float(v) for s in series for v in s.get("values", [])]
        for s_idx, s in enumerate(series):
            vals = [float(v) for v in s.get("values", [])]
            color = s.get("color") or theme.chart_palette[s_idx % len(theme.chart_palette)]
            lw = 2.8 if s_idx == 0 else 2.1
            ax.plot(x, vals, marker="o", markersize=6.2, linewidth=lw, color=color, label=s.get("name", ""), zorder=4)
            if chart_type == "area" or (len(series) == 1 and s_idx == 0):
                ax.fill_between(x, vals, color=color, alpha=0.12, zorder=2)
            label_points = set(range(len(vals))) if len(vals) <= 7 else {0, len(vals) - 1}
            for i in sorted(label_points):
                if 0 <= i < len(vals):
                    ax.annotate(
                        _fmt_value(vals[i], prefix, suffix, decimals),
                        (x[i], vals[i]),
                        textcoords="offset points",
                        xytext=(0, 9 if s_idx == 0 else -14),
                        ha="center",
                        fontsize=8.8,
                        fontweight="bold" if (i == len(vals) - 1 or s_idx == 0) else "normal",
                        color=color if s_idx == 0 else theme.text_secondary,
                    )
        _clean_axes(ax, theme, grid_axis="y")
        ax.set_xticks(x)
        ax.set_xticklabels(labels, fontweight="normal", color=theme.text_primary)
        min_v = min(all_vals) if all_vals else 0.0
        max_v = max(all_vals) if all_vals else 1.0
        ax.set_ylim(0 if min_v >= 0 else min_v * 1.15, max_v * 1.24 if max_v > 0 else 1.0)
        ax.yaxis.set_major_locator(mticker.MaxNLocator(5))
        if prefix or suffix:
            axis_dec = 1 if max_v < 10 else 0
            ax.yaxis.set_major_formatter(mticker.FuncFormatter(lambda v, _: _fmt_value(v, prefix, suffix, axis_dec)))
        if len(series) > 1:
            ax.legend(frameon=False, loc="upper left", bbox_to_anchor=(0.0, 1.06), ncol=min(len(series), 4), fontsize=9.0)
        if unit_label:
            ax.set_ylabel(unit_label, fontsize=8.8, color=theme.text_muted, labelpad=6)
        fig.subplots_adjust(left=0.11, right=0.96, top=top_margin - (0.06 if len(series) > 1 else 0.0), bottom=0.14)

    elif chart_type == "donut":
        labels = list(chart_spec.get("labels", []))
        values = [float(v) for v in chart_spec.get("values", [])]
        total = sum(values) or 1.0
        colors = [theme.chart_palette[i % len(theme.chart_palette)] for i in range(len(values))]
        wedges, _ = ax.pie(
            values,
            startangle=90,
            counterclock=False,
            colors=colors,
            wedgeprops={"width": 0.36, "edgecolor": theme.surface, "linewidth": 2.5},
        )
        center_value = chart_spec.get("center_value", _fmt_value(total, prefix, suffix, decimals))
        center_label = chart_spec.get("center_label", "Total")
        ax.text(0, 0.08, str(center_value), ha="center", va="center", fontsize=20, fontweight="bold", color=theme.text_primary)
        ax.text(0, -0.15, str(center_label), ha="center", va="center", fontsize=9.5, color=theme.text_muted)

        legend_labels = []
        for lbl, val in zip(labels, values):
            v_str = _fmt_value(val, prefix, suffix, decimals)
            if suffix.strip() == "%":
                legend_labels.append(f"{lbl}  ({v_str})")
            else:
                legend_labels.append(f"{lbl}  —  {v_str} ({(val / total) * 100:.0f}%)")

        if width_in < 6.4:
            ax.legend(wedges, legend_labels, loc="upper center", bbox_to_anchor=(0.5, -0.02), ncol=1 if len(labels) <= 3 else 2, frameon=False, fontsize=9.2, labelcolor=theme.text_primary)
            ax.set_aspect("equal")
            fig.subplots_adjust(left=0.06, right=0.94, top=top_margin, bottom=0.22)
        else:
            ax.legend(wedges, legend_labels, loc="center left", bbox_to_anchor=(0.95, 0.5), frameon=False, fontsize=9.5, labelcolor=theme.text_primary)
            ax.set_aspect("equal")
            fig.subplots_adjust(left=0.02, right=0.56, top=top_margin, bottom=0.06)

    elif chart_type == "funnel":
        labels = list(chart_spec.get("labels", []))
        values = [float(v) for v in chart_spec.get("values", [])]
        n = len(labels)
        y = np.arange(n)[::-1]
        max_v = max(values) if values else 1.0
        lefts = [(max_v - v) / 2.0 for v in values]
        colors = [blend_hex(theme.accent, theme.accent_secondary, i / max(n - 1, 1)) for i in range(n)]
        ax.barh(y, values, left=lefts, height=0.62, color=colors, edgecolor="none", zorder=3)
        _clean_axes(ax, theme, grid_axis="none")
        ax.set_yticks([])
        ax.set_xticks([])
        ax.set_xlim(-max_v * 0.34, max_v * 1.34)
        for idx, (yi, lbl, val) in enumerate(zip(y, labels, values)):
            pct = (val / values[0] * 100.0) if values[0] else 0.0
            ax.text(-max_v * 0.32, yi, lbl, va="center", ha="left", fontsize=10, fontweight="semibold", color=theme.text_primary)
            ax.text(max_v / 2.0, yi, _fmt_value(val, prefix, suffix, decimals), va="center", ha="center", fontsize=10.2, fontweight="bold", color="#FFFFFF")
            ax.text(max_v * 1.03, yi, "100%" if idx == 0 else f"{pct:.1f}% of top", va="center", ha="left", fontsize=9.2, fontweight="normal", color=theme.text_muted)
        fig.subplots_adjust(left=0.02, right=0.98, top=top_margin, bottom=0.06)
    else:
        raise ValueError(f"Unsupported chart type: '{chart_type}'")

    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(str(out_path), dpi=dpi, transparent=True)
    plt.close(fig)
    return out_path


def add_native_chart(slide, chart_spec: Dict[str, Any], theme: Theme, x: float, y: float, w: float, h: float) -> None:
    ctype = str(chart_spec.get("type", "bar")).strip().lower()
    xl_map = {
        "hbar": XL_CHART_TYPE.BAR_CLUSTERED,
        "bar": XL_CHART_TYPE.COLUMN_CLUSTERED,
        "grouped_bar": XL_CHART_TYPE.COLUMN_CLUSTERED,
        "line": XL_CHART_TYPE.LINE_MARKERS,
        "area": XL_CHART_TYPE.AREA,
        "donut": XL_CHART_TYPE.DOUGHNUT,
        "funnel": XL_CHART_TYPE.BAR_CLUSTERED,
    }
    xl_type = xl_map.get(ctype, XL_CHART_TYPE.COLUMN_CLUSTERED)
    data = CategoryChartData()
    data.categories = list(chart_spec.get("labels", []))
    series = chart_spec.get("series")
    if series:
        for s in series:
            data.add_series(s.get("name", "Series"), [float(v) for v in s.get("values", [])])
    else:
        data.add_series(chart_spec.get("title", "Value"), [float(v) for v in chart_spec.get("values", [])])

    chart = slide.shapes.add_chart(xl_type, Inches(x), Inches(y), Inches(w), Inches(h), data).chart
    if chart_spec.get("title"):
        chart.has_title = True
        chart.chart_title.text_frame.text = str(chart_spec["title"])
    chart.has_legend = bool(series and len(series) > 1) or ctype == "donut"
    if chart.has_legend:
        chart.legend.position = XL_LEGEND_POSITION.BOTTOM
        chart.legend.font.size = Pt(9)
    for idx, s in enumerate(chart.series):
        s.format.fill.solid()
        s.format.fill.fore_color.rgb = rgb(theme.chart_palette[idx % len(theme.chart_palette)])


def place_chart(slide, chart_spec: Dict[str, Any], theme: Theme, x: float, y: float, w: float, h: float, png_path: Path) -> None:
    if HAS_MATPLOTLIB:
        render_chart_png(chart_spec, theme, png_path, width_in=w, height_in=h, dpi=300)
        slide.shapes.add_picture(str(png_path), Inches(x), Inches(y), width=Inches(w), height=Inches(h))
    else:
        add_native_chart(slide, chart_spec, theme, x, y, w, h)
