// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper DesignSystem, Themes & Media — Host C11 Verification Test Suite

#include <assert.h>
#include <stdio.h>
#include <string.h>

#include "../DesignSystem/vesper_design_tokens_c.h"
#include "../Media/vesper_media_policy_c.h"

static void test_theme_palettes_and_wcag_contrast(void) {
    assert(vesper_theme_count() == 5);
    int checks = 0;

    for (int id = 0; id < 5; id++) {
        VesperThemePaletteC p;
        assert(vesper_theme_get_palette((VesperThemeID)id, &p));
        assert(p.slug != NULL && strlen(p.slug) > 0);

        /* Primary text vs background & surface: must meet WCAG AA (>= 4.5:1) */
        double r_bg = vesper_wcag_contrast_ratio(p.text_primary, p.background);
        double r_sf = vesper_wcag_contrast_ratio(p.text_primary, p.surface);
        double r_sec = vesper_wcag_contrast_ratio(p.text_secondary, p.surface);
        double r_out = vesper_wcag_contrast_ratio(p.outgoing_text, p.outgoing_bubble);
        double r_in = vesper_wcag_contrast_ratio(p.incoming_text, p.incoming_bubble);
        double r_pos = vesper_wcag_contrast_ratio(p.status_positive, p.surface);
        double r_warn = vesper_wcag_contrast_ratio(p.status_warning, p.surface);
        double r_err = vesper_wcag_contrast_ratio(p.status_danger, p.surface);

        printf("  theme=%-18s bg=%.2f sf=%.2f sec=%.2f out=%.2f in=%.2f pos=%.2f warn=%.2f err=%.2f\n",
               p.slug, r_bg, r_sf, r_sec, r_out, r_in, r_pos, r_warn, r_err);

        assert(vesper_wcag_meets_aa(p.text_primary, p.background, false));
        assert(vesper_wcag_meets_aa(p.text_primary, p.surface, false));
        assert(vesper_wcag_meets_aa(p.text_secondary, p.surface, false));
        assert(vesper_wcag_meets_aa(p.outgoing_text, p.outgoing_bubble, false));
        assert(vesper_wcag_meets_aa(p.incoming_text, p.incoming_bubble, false));
        assert(vesper_wcag_meets_aa(p.status_positive, p.surface, false));
        assert(vesper_wcag_meets_aa(p.status_warning, p.surface, false));
        assert(vesper_wcag_meets_aa(p.status_danger, p.surface, false));
        checks += 8;
    }

    /* AMOLED Black must be true #000000 for OLED battery savings on iPhone 11 Pro */
    VesperThemePaletteC amoled;
    assert(vesper_theme_get_palette(VESPER_THEME_AMOLED_BLACK, &amoled));
    assert(amoled.background.r == 0 && amoled.background.g == 0 && amoled.background.b == 0);
    assert(amoled.is_dark);

    printf("  WCAG 2.1 AA contrast checks: %d/%d PASS\n", checks, checks);
}

static void test_media_budgets_and_bitmap_estimator(void) {
    VesperMediaBudgetC normal, thermal, mem;
    vesper_media_compute_budget(VESPER_MEDIA_HIGH, false, false, &normal);
    assert(normal.hardware_decode_preferred);
    assert(normal.strip_exif_on_send);
    assert(!normal.autoplay_video_cellular);
    assert(normal.max_height_px == 1080u);
    assert(normal.cache_limit_mb == 512u);

    vesper_media_compute_budget(VESPER_MEDIA_ORIGINAL, true, false, &thermal);
    assert(!thermal.autoplay_video_wifi);
    assert(!thermal.autoplay_gifs);
    assert(thermal.preload_neighbors == 0u);
    assert(thermal.max_concurrent_downloads == 1u);
    assert(thermal.max_height_px == 720u);

    vesper_media_compute_budget(VESPER_MEDIA_HIGH, false, true, &mem);
    assert(mem.max_image_edge_px == 1024u);
    assert(mem.cache_limit_mb == 128u);
    assert(mem.preload_neighbors == 0u);

    /* 4032x3024 iPhone camera photo downsampled to max edge 1024 -> 1024x768x4 = 3,145,728 B */
    uint64_t raw_bytes = vesper_media_estimate_bitmap_bytes(4032u, 3024u, 1024u);
    assert(raw_bytes == (uint64_t)1024u * 768u * 4u);
    assert(vesper_media_estimate_bitmap_bytes(0, 100, 1024) == 0);
    puts("  Media budgets & RGBA downsampling estimator: PASS");
}

int main(void) {
    puts("vesper_design_media_test:");
    test_theme_palettes_and_wcag_contrast();
    test_media_budgets_and_bitmap_estimator();
    puts("vesper_design_media_test: ALL PASS");
    return 0;
}
