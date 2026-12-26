// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper Design System — Pure C11 Palette & Contrast Core (Linux-compilable & testable)

#ifndef VESPER_DESIGN_TOKENS_C_H
#define VESPER_DESIGN_TOKENS_C_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum VesperThemeID {
    VESPER_THEME_LIGHT = 0,
    VESPER_THEME_DARK = 1,
    VESPER_THEME_AMOLED_BLACK = 2,
    VESPER_THEME_NOCTURNE_BLUE = 3,
    VESPER_THEME_GRAPHITE_MINIMAL = 4,
} VesperThemeID;

typedef struct VesperRGB {
    uint8_t r;
    uint8_t g;
    uint8_t b;
} VesperRGB;

typedef struct VesperThemePaletteC {
    VesperThemeID id;
    const char *slug;
    bool is_dark;
    VesperRGB background;
    VesperRGB background_elevated;
    VesperRGB surface;
    VesperRGB surface_secondary;
    VesperRGB hairline;
    VesperRGB text_primary;
    VesperRGB text_secondary;
    VesperRGB text_tertiary;
    VesperRGB accent;
    VesperRGB outgoing_bubble;
    VesperRGB incoming_bubble;
    VesperRGB outgoing_text;
    VesperRGB incoming_text;
    VesperRGB status_positive;
    VesperRGB status_warning;
    VesperRGB status_danger;
} VesperThemePaletteC;

bool vesper_theme_get_palette(VesperThemeID id, VesperThemePaletteC *out_palette);
size_t vesper_theme_count(void);
double vesper_wcag_relative_luminance(VesperRGB c);
double vesper_wcag_contrast_ratio(VesperRGB fg, VesperRGB bg);
bool vesper_wcag_meets_aa(VesperRGB fg, VesperRGB bg, bool large_text);

#ifdef __cplusplus
}
#endif

#endif /* VESPER_DESIGN_TOKENS_C_H */
