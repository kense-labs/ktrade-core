// KTrade Core — Vela Theme & Design Tokens
// Exact derivation rules ported from LuxAlgo/Vela (`packages/vela-ui/src/lib/tokens.ts` & `theme.ts`).

namespace kt_theme;

import std;
import .palette;

enum ThemeMode {
    Dark,
    Light,
}

// The 7 fundamental ChartTheme fields (single source of truth for all UI tokens)
struct ChartTheme {
    dark:         bool = true,
    background:   Rgba = Rgba { .. },
    text_color:   Rgba = Rgba { .. },
    grid_color:   Rgba = Rgba { .. },
    border_color: Rgba = Rgba { .. },
    up_color:     Rgba = Rgba { .. },
    down_color:   Rgba = Rgba { .. },
}

// Complete Vela design tokens derived from ChartTheme + static chrome geometry
struct VelaTokens {
    chart:                ChartTheme = ChartTheme { .. },
    dark:                 bool = true,

    // Surfaces
    bg:                   Rgba = Rgba { .. },
    surface:              Rgba = Rgba { .. },
    surface_elev:         Rgba = Rgba { .. },
    surface_overlay:      Rgba = Rgba { .. },
    surface_sunken:       Rgba = Rgba { .. },

    // Foregrounds
    fg:                   Rgba = Rgba { .. },
    fg_muted:             Rgba = Rgba { .. },
    fg_faint:             Rgba = Rgba { .. },
    fg_bright:            Rgba = Rgba { .. },
    fg_on_fill:           Rgba = Rgba { .. },

    // Borders & dividers
    border:               Rgba = Rgba { .. },
    border_strong:        Rgba = Rgba { .. },
    border_soft:          Rgba = Rgba { .. },
    border_faint:         Rgba = Rgba { .. },

    // Interactive states
    hover:                Rgba = Rgba { .. },
    active:               Rgba = Rgba { .. },
    hover_strong:         Rgba = Rgba { .. },
    focus:                Rgba = Rgba { .. },
    focus_soft:           Rgba = Rgba { .. },
    separator_hover_band: Rgba = Rgba { .. },
    separator_hover_line: Rgba = Rgba { .. },
    scroll:               Rgba = Rgba { .. },

    // Brand & Semantic
    accent:               Rgba = Rgba { .. },
    accent_bright:        Rgba = Rgba { .. },
    highlight:            Rgba = Rgba { .. },
    selected_bg:          Rgba = Rgba { .. },
    selected_fg:          Rgba = Rgba { .. },
    up:                   Rgba = Rgba { .. },
    down:                 Rgba = Rgba { .. },
    profit:               Rgba = Rgba { .. },
    loss:                 Rgba = Rgba { .. },
    danger:               Rgba = Rgba { .. },
    crosshair:            Rgba = Rgba { .. },
    chip_plate:           Rgba = Rgba { .. },
    watermark:            Rgba = Rgba { .. },

    // Shadows & Backdrop
    shadow_color:         Rgba = Rgba { .. },
    backdrop:             Rgba = Rgba { .. },

    // Static Spacing & Radii (px)
    space_1:              f32 = 4.0,
    space_2:              f32 = 8.0,
    space_3:              f32 = 12.0,
    space_4:              f32 = 16.0,
    radius_sm:            f32 = 4.0,
    radius_md:            f32 = 6.0,
    radius_lg:            f32 = 10.0,
    font_size_sm:         f32 = 11.0,
    font_size_md:         f32 = 12.0,
    font_size_lg:         f32 = 14.0,
}

// Exact Vela layout geometry constants (px)
const TOPBAR_H:          f32 = 38.0;
const BOTTOMBAR_H:       f32 = 38.0;
const DRAWING_TOOLBAR_W: f32 = 44.0;
const SIDEBAR_W:         f32 = 44.0;
const SIDE_PANEL_W:      f32 = 280.0;
const AXIS_MASTER_W:     f32 = 64.0;
const AXIS_MERGED_W:     f32 = 56.0;
const TIME_AXIS_H:       f32 = 22.0;
const PANE_SEPARATOR_PX: f32 = 3.0;

fn dark_chart_theme() -> ChartTheme {
    ChartTheme {
        dark:         true,
        background:   hex(0x151619), // #151619
        text_color:   hex(0xB2B5BE), // #b2b5be
        grid_color:   hex(0x20222C), // #20222c
        border_color: hex(0x2A2B30), // #2a2b30
        up_color:     col_bullish(), // #089981
        down_color:   col_bearish(), // #f23645
    }
}

fn light_chart_theme() -> ChartTheme {
    ChartTheme {
        dark:         false,
        background:   hex(0xFFFFFF), // #ffffff
        text_color:   hex(0x1E293B), // #1e293b
        grid_color:   hex(0xE8ECF2), // soft crisp light grid
        border_color: hex(0xD4DAE3), // #d4dae3
        up_color:     col_bullish(), // #089981
        down_color:   col_bearish(), // #f23645
    }
}

fn derive_tokens(chart: ChartTheme) -> VelaTokens {
    let dark = is_dark_color(chart.background);
    let white = hex(0xFFFFFF);
    let black = hex(0x000000);
    let wash_base = if dark { white } else { black };

    let surf = if dark { hex(0x191B20) } else { mix_color(chart.background, black, 0.025) };
    let surf_elev = if dark { hex(0x1E2028) } else { hex(0xFFFFFF) };
    let surf_overlay = if dark { hex(0x22252E) } else { hex(0xFFFFFF) };
    let surf_sunken = if dark { hex(0x111215) } else { mix_color(chart.background, black, 0.045) };

    let fg_bright = if dark { hex(0xF0F3FA) } else { hex(0x0F172A) };
    let fg_muted = if dark { hex(0x8B909C) } else { hex(0x64748B) };
    let fg_faint = if dark { hex(0x5E636F) } else { hex(0x94A3B8) };

    let border_strong = if dark { hex(0x34353B) } else { with_alpha(chart.text_color, 0.28) };
    let border_faint = with_alpha(chart.text_color, 0.08);

    VelaTokens {
        chart:                chart,
        dark:                 dark,
        bg:                   chart.background,
        surface:              surf,
        surface_elev:         surf_elev,
        surface_overlay:      surf_overlay,
        surface_sunken:       surf_sunken,
        fg:                   chart.text_color,
        fg_muted:             fg_muted,
        fg_faint:             fg_faint,
        fg_bright:            fg_bright,
        fg_on_fill:           white,
        border:               chart.border_color,
        border_strong:        border_strong,
        border_soft:          chart.border_color,
        border_faint:         border_faint,
        hover:                with_alpha(wash_base, 0.06),
        active:               with_alpha(wash_base, 0.10),
        hover_strong:         with_alpha(wash_base, 0.16),
        focus:                with_alpha(chart.text_color, 0.50),
        focus_soft:           with_alpha(chart.text_color, 0.12),
        separator_hover_band: with_alpha(chart.text_color, 0.10),
        separator_hover_line: with_alpha(chart.text_color, 0.55),
        scroll:               chart.border_color,
        accent:               col_accent(),
        accent_bright:        col_accent_bright(),
        highlight:            col_highlight(),
        selected_bg:          if dark { hex(0xF0F3FA) } else { chart.text_color },
        selected_fg:          if dark { chart.background } else { white },
        up:                   chart.up_color,
        down:                 chart.down_color,
        profit:               chart.up_color,
        loss:                 chart.down_color,
        danger:               chart.down_color,
        crosshair:            col_crosshair(),
        chip_plate:           col_chip_plate(),
        watermark:            if dark { with_alpha(white, 0.045) } else { with_alpha(black, 0.05) },
        shadow_color:         with_alpha(black, if dark { 0.50 } else { 0.18 }),
        backdrop:             with_alpha(black, 0.45),
        space_1:              4.0,
        space_2:              8.0,
        space_3:              12.0,
        space_4:              16.0,
        radius_sm:            4.0,
        radius_md:            6.0,
        radius_lg:            10.0,
        font_size_sm:         11.0,
        font_size_md:         12.0,
        font_size_lg:         14.0,
    }
}

fn tokens_for_mode(mode: ThemeMode) -> VelaTokens {
    match mode {
        Dark  => derive_tokens(dark_chart_theme()),
        Light => derive_tokens(light_chart_theme()),
    }
}
