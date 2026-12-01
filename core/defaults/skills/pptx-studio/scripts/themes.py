"""Curated executive presentation themes and color helpers for pptx-studio."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Dict, Tuple
from pptx.dml.color import RGBColor


@dataclass(frozen=True)
class Theme:
    name: str
    label: str
    best_for: str
    font_heading: str
    font_body: str
    font_mono: str
    bg_light: str
    surface: str
    surface_alt: str
    border: str
    text_primary: str
    text_secondary: str
    text_muted: str
    bg_dark: str
    surface_dark: str
    border_dark: str
    text_on_dark: str
    text_on_dark_muted: str
    accent: str
    accent_soft: str
    accent_dark: str
    accent_secondary: str
    positive: str
    positive_bg: str
    negative: str
    negative_bg: str
    warning: str
    warning_bg: str
    chart_palette: Tuple[str, ...]


THEMES: Dict[str, Theme] = {
    "obsidian_editorial": Theme(
        name="obsidian_editorial",
        label="Obsidian Editorial",
        best_for="Morning AI briefings, tech intelligence, research synthesis, strategy decks",
        font_heading="Segoe UI",
        font_body="Segoe UI",
        font_mono="Consolas",
        bg_light="#F7F8FA",
        surface="#FFFFFF",
        surface_alt="#EEF1F6",
        border="#DCE2EC",
        text_primary="#0F172A",
        text_secondary="#334155",
        text_muted="#64748B",
        bg_dark="#0B1120",
        surface_dark="#131D33",
        border_dark="#233252",
        text_on_dark="#F8FAFC",
        text_on_dark_muted="#94A3B8",
        accent="#2563EB",
        accent_soft="#DBEAFE",
        accent_dark="#1D4ED8",
        accent_secondary="#0EA5E9",
        positive="#059669",
        positive_bg="#D1FAE5",
        negative="#DC2626",
        negative_bg="#FEE2E2",
        warning="#D97706",
        warning_bg="#FEF3C7",
        chart_palette=("#2563EB", "#0EA5E9", "#6366F1", "#14B8A6", "#F59E0B", "#94A3B8"),
    ),
    "alpine_exec": Theme(
        name="alpine_exec",
        label="Alpine Executive",
        best_for="CRM reviews, Odoo pipeline decks, board decks, quarterly sales & SaaS metrics",
        font_heading="Segoe UI",
        font_body="Segoe UI",
        font_mono="Consolas",
        bg_light="#F8FAFC",
        surface="#FFFFFF",
        surface_alt="#F1F5F9",
        border="#CBD5E1",
        text_primary="#0F172A",
        text_secondary="#334155",
        text_muted="#64748B",
        bg_dark="#0D2137",
        surface_dark="#14304F",
        border_dark="#24486E",
        text_on_dark="#F8FAFC",
        text_on_dark_muted="#9FB3C8",
        accent="#0F766E",
        accent_soft="#CCFBF1",
        accent_dark="#115E59",
        accent_secondary="#0284C7",
        positive="#059669",
        positive_bg="#DCFCE7",
        negative="#E11D48",
        negative_bg="#FFE4E6",
        warning="#D97706",
        warning_bg="#FEF3C7",
        chart_palette=("#0F766E", "#0284C7", "#14B8A6", "#64748B", "#F59E0B", "#94A3B8"),
    ),
    "warm_editorial": Theme(
        name="warm_editorial",
        label="Warm Editorial (FT / Economist)",
        best_for="Macro analysis, executive essays, market outlooks, investor letters",
        font_heading="Georgia",
        font_body="Segoe UI",
        font_mono="Consolas",
        bg_light="#FAF7F2",
        surface="#FFFFFF",
        surface_alt="#F2ECE1",
        border="#E2D9C8",
        text_primary="#1C1917",
        text_secondary="#44403C",
        text_muted="#78716C",
        bg_dark="#1C1917",
        surface_dark="#292524",
        border_dark="#44403C",
        text_on_dark="#FAF7F2",
        text_on_dark_muted="#A8A29E",
        accent="#C2410C",
        accent_soft="#FFEDD5",
        accent_dark="#9A3412",
        accent_secondary="#0F766E",
        positive="#15803D",
        positive_bg="#DCFCE7",
        negative="#B91C1C",
        negative_bg="#FEE2E2",
        warning="#B45309",
        warning_bg="#FEF3C7",
        chart_palette=("#C2410C", "#0F766E", "#D97706", "#57534E", "#2563EB", "#A8A29E"),
    ),
    "midnight_pulse": Theme(
        name="midnight_pulse",
        label="Midnight Pulse",
        best_for="Product launches, developer platforms, AI engineering reviews, pitch decks",
        font_heading="Segoe UI",
        font_body="Segoe UI",
        font_mono="Consolas",
        bg_light="#F7F7FB",
        surface="#FFFFFF",
        surface_alt="#EFEFF8",
        border="#DDDDE8",
        text_primary="#111022",
        text_secondary="#3B3A54",
        text_muted="#6E6D85",
        bg_dark="#100F1F",
        surface_dark="#1A1833",
        border_dark="#2E2B54",
        text_on_dark="#F8F8FF",
        text_on_dark_muted="#A5A3C4",
        accent="#6D28D9",
        accent_soft="#EDE9FE",
        accent_dark="#5B21B6",
        accent_secondary="#06B6D4",
        positive="#059669",
        positive_bg="#D1FAE5",
        negative="#E11D48",
        negative_bg="#FFE4E6",
        warning="#D97706",
        warning_bg="#FEF3C7",
        chart_palette=("#6D28D9", "#06B6D4", "#EC4899", "#4F46E5", "#F59E0B", "#94A3B8"),
    ),
    "forest_signal": Theme(
        name="forest_signal",
        label="Forest Signal",
        best_for="Operations, sustainability, healthcare, finance & supply-chain briefings",
        font_heading="Segoe UI",
        font_body="Segoe UI",
        font_mono="Consolas",
        bg_light="#F6F9F7",
        surface="#FFFFFF",
        surface_alt="#EBF2EE",
        border="#D3E0D8",
        text_primary="#102119",
        text_secondary="#2F463B",
        text_muted="#5C7568",
        bg_dark="#0D221A",
        surface_dark="#163529",
        border_dark="#265040",
        text_on_dark="#F3FAF6",
        text_on_dark_muted="#95B5A6",
        accent="#15803D",
        accent_soft="#DCFCE7",
        accent_dark="#166534",
        accent_secondary="#0D9488",
        positive="#15803D",
        positive_bg="#DCFCE7",
        negative="#DC2626",
        negative_bg="#FEE2E2",
        warning="#CA8A04",
        warning_bg="#FEF9C3",
        chart_palette=("#15803D", "#0D9488", "#CA8A04", "#2563EB", "#475569", "#94A3B8"),
    ),
}


def get_theme(name: str | None) -> Theme:
    if not name:
        return THEMES["obsidian_editorial"]
    key = name.strip().lower().replace("-", "_").replace(" ", "_")
    if key not in THEMES:
        available = ", ".join(sorted(THEMES.keys()))
        raise ValueError(f"Unknown theme '{name}'. Available themes: {available}")
    return THEMES[key]


def hex_to_rgb_tuple(hex_color: str) -> Tuple[int, int, int]:
    h = hex_color.strip().lstrip("#")
    if len(h) != 6:
        raise ValueError(f"Invalid hex color: {hex_color}")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))


def rgb(hex_color: str) -> RGBColor:
    r, g, b = hex_to_rgb_tuple(hex_color)
    return RGBColor(r, g, b)


def blend_hex(c1: str, c2: str, t: float) -> str:
    r1, g1, b1 = hex_to_rgb_tuple(c1)
    r2, g2, b2 = hex_to_rgb_tuple(c2)
    r = int(round(r1 + (r2 - r1) * t))
    g = int(round(g1 + (g2 - g1) * t))
    b = int(round(b1 + (b2 - b1) * t))
    return f"#{r:02X}{g:02X}{b:02X}"
