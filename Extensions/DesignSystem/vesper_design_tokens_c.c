// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper Design System — Pure C11 Palette & WCAG 2.1 Contrast Verification Core

#include "vesper_design_tokens_c.h"

#include <math.h>
#include <stddef.h>

static const VesperThemePaletteC kVesperPalettes[] = {
    /* Light */
    {
        .id = VESPER_THEME_LIGHT,
        .slug = "light",
        .is_dark = false,
        .background = {247, 248, 250},
        .background_elevated = {255, 255, 255},
        .surface = {255, 255, 255},
        .surface_secondary = {239, 242, 246},
        .hairline = {216, 222, 230},
        .text_primary = {18, 22, 29},
        .text_secondary = {74, 83, 98},
        .text_tertiary = {104, 114, 130},
        .accent = {43, 89, 214},
        .outgoing_bubble = {43, 89, 214},
        .incoming_bubble = {255, 255, 255},
        .outgoing_text = {255, 255, 255},
        .incoming_text = {18, 22, 29},
        .status_positive = {22, 121, 79},
        .status_warning = {154, 96, 0},
        .status_danger = {185, 28, 28},
    },
    /* Dark */
    {
        .id = VESPER_THEME_DARK,
        .slug = "dark",
        .is_dark = true,
        .background = {15, 18, 23},
        .background_elevated = {22, 26, 33},
        .surface = {24, 29, 37},
        .surface_secondary = {32, 39, 49},
        .hairline = {46, 54, 67},
        .text_primary = {238, 241, 246},
        .text_secondary = {167, 176, 190},
        .text_tertiary = {134, 144, 160},
        .accent = {112, 152, 255},
        .outgoing_bubble = {38, 72, 168},
        .incoming_bubble = {28, 34, 44},
        .outgoing_text = {245, 247, 252},
        .incoming_text = {238, 241, 246},
        .status_positive = {74, 210, 149},
        .status_warning = {245, 184, 65},
        .status_danger = {255, 114, 110},
    },
    /* AMOLED Black (true #000000 for iPhone 11 Pro OLED) */
    {
        .id = VESPER_THEME_AMOLED_BLACK,
        .slug = "amoled_black",
        .is_dark = true,
        .background = {0, 0, 0},
        .background_elevated = {10, 12, 16},
        .surface = {14, 16, 20},
        .surface_secondary = {24, 28, 34},
        .hairline = {38, 43, 52},
        .text_primary = {242, 244, 248},
        .text_secondary = {170, 178, 190},
        .text_tertiary = {138, 146, 160},
        .accent = {120, 160, 255},
        .outgoing_bubble = {34, 64, 150},
        .incoming_bubble = {22, 25, 31},
        .outgoing_text = {248, 250, 255},
        .incoming_text = {242, 244, 248},
        .status_positive = {74, 216, 152},
        .status_warning = {247, 190, 74},
        .status_danger = {255, 118, 114},
    },
    /* Nocturne Blue */
    {
        .id = VESPER_THEME_NOCTURNE_BLUE,
        .slug = "nocturne_blue",
        .is_dark = true,
        .background = {11, 18, 32},
        .background_elevated = {16, 26, 46},
        .surface = {20, 32, 54},
        .surface_secondary = {28, 43, 70},
        .hairline = {44, 62, 92},
        .text_primary = {235, 242, 252},
        .text_secondary = {165, 182, 208},
        .text_tertiary = {136, 154, 182},
        .accent = {104, 174, 255},
        .outgoing_bubble = {36, 86, 164},
        .incoming_bubble = {24, 38, 64},
        .outgoing_text = {246, 250, 255},
        .incoming_text = {235, 242, 252},
        .status_positive = {78, 214, 162},
        .status_warning = {245, 192, 82},
        .status_danger = {255, 120, 120},
    },
    /* Graphite Minimal */
    {
        .id = VESPER_THEME_GRAPHITE_MINIMAL,
        .slug = "graphite_minimal",
        .is_dark = true,
        .background = {22, 22, 24},
        .background_elevated = {30, 30, 33},
        .surface = {34, 34, 37},
        .surface_secondary = {46, 46, 50},
        .hairline = {62, 62, 68},
        .text_primary = {240, 240, 242},
        .text_secondary = {180, 180, 186},
        .text_tertiary = {152, 152, 158},
        .accent = {130, 164, 242},
        .outgoing_bubble = {58, 78, 128},
        .incoming_bubble = {42, 42, 46},
        .outgoing_text = {248, 248, 250},
        .incoming_text = {240, 240, 242},
        .status_positive = {90, 212, 154},
        .status_warning = {242, 192, 92},
        .status_danger = {255, 126, 122},
    },
};

size_t vesper_theme_count(void) {
    return sizeof(kVesperPalettes) / sizeof(kVesperPalettes[0]);
}

bool vesper_theme_get_palette(VesperThemeID id, VesperThemePaletteC *out_palette) {
    if (out_palette == NULL) {
        return false;
    }
    size_t count = vesper_theme_count();
    for (size_t i = 0; i < count; i++) {
        if (kVesperPalettes[i].id == id) {
            *out_palette = kVesperPalettes[i];
            return true;
        }
    }
    return false;
}

static double linearize_channel(uint8_t value) {
    double s = (double)value / 255.0;
    return (s <= 0.03928) ? (s / 12.92) : pow((s + 0.055) / 1.055, 2.4);
}

double vesper_wcag_relative_luminance(VesperRGB c) {
    return 0.2126 * linearize_channel(c.r)
         + 0.7152 * linearize_channel(c.g)
         + 0.0722 * linearize_channel(c.b);
}

double vesper_wcag_contrast_ratio(VesperRGB fg, VesperRGB bg) {
    double l1 = vesper_wcag_relative_luminance(fg);
    double l2 = vesper_wcag_relative_luminance(bg);
    double hi = (l1 > l2) ? l1 : l2;
    double lo = (l1 < l2) ? l1 : l2;
    return (hi + 0.05) / (lo + 0.05);
}

bool vesper_wcag_meets_aa(VesperRGB fg, VesperRGB bg, bool large_text) {
    double ratio = vesper_wcag_contrast_ratio(fg, bg);
    return ratio >= (large_text ? 3.0 : 4.5);
}
