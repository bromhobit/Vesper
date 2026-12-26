// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper Media — Pure C11 Bounded Media Policy & Downsampled Bitmap Estimator

#include "vesper_media_policy_c.h"

void vesper_media_compute_budget(
    VesperMediaPresetC preset,
    bool thermal_throttled,
    bool memory_warning,
    VesperMediaBudgetC *out_budget
) {
    if (out_budget == NULL) {
        return;
    }

    VesperMediaBudgetC b;
    b.hardware_decode_preferred = true;
    b.strip_exif_on_send = true;
    b.autoplay_video_cellular = false;

    switch (preset) {
        case VESPER_MEDIA_DATA_SAVER:
            b.max_height_px = 480u;
            b.max_image_edge_px = 1280u;
            b.cache_limit_mb = 128u;
            b.preload_neighbors = 0u;
            b.max_concurrent_downloads = 1u;
            b.autoplay_video_wifi = false;
            b.autoplay_gifs = false;
            break;
        case VESPER_MEDIA_BALANCED:
            b.max_height_px = 720u;
            b.max_image_edge_px = 1600u;
            b.cache_limit_mb = 256u;
            b.preload_neighbors = 1u;
            b.max_concurrent_downloads = 2u;
            b.autoplay_video_wifi = true;
            b.autoplay_gifs = true;
            break;
        case VESPER_MEDIA_HIGH:
            b.max_height_px = 1080u;
            b.max_image_edge_px = 2048u;
            b.cache_limit_mb = 512u;
            b.preload_neighbors = 1u;
            b.max_concurrent_downloads = 3u;
            b.autoplay_video_wifi = true;
            b.autoplay_gifs = true;
            break;
        case VESPER_MEDIA_ORIGINAL:
            b.max_height_px = 4320u;
            b.max_image_edge_px = 4096u;
            b.cache_limit_mb = 1024u;
            b.preload_neighbors = 2u;
            b.max_concurrent_downloads = 4u;
            b.autoplay_video_wifi = true;
            b.autoplay_gifs = true;
            break;
        default:
            b.max_height_px = 720u;
            b.max_image_edge_px = 1600u;
            b.cache_limit_mb = 256u;
            b.preload_neighbors = 1u;
            b.max_concurrent_downloads = 2u;
            b.autoplay_video_wifi = false;
            b.autoplay_gifs = false;
            break;
    }

    if (thermal_throttled) {
        b.autoplay_video_wifi = false;
        b.autoplay_video_cellular = false;
        b.autoplay_gifs = false;
        b.preload_neighbors = 0u;
        b.max_concurrent_downloads = 1u;
        if (b.max_height_px > 720u) {
            b.max_height_px = 720u;
        }
    }

    if (memory_warning) {
        b.preload_neighbors = 0u;
        b.max_concurrent_downloads = 1u;
        if (b.max_image_edge_px > 1024u) {
            b.max_image_edge_px = 1024u;
        }
        if (b.cache_limit_mb > 128u) {
            b.cache_limit_mb = 128u;
        }
    }

    *out_budget = b;
}

uint64_t vesper_media_estimate_bitmap_bytes(
    uint32_t src_width,
    uint32_t src_height,
    uint32_t max_edge_px
) {
    if (src_width == 0u || src_height == 0u || max_edge_px == 0u) {
        return 0u;
    }
    uint32_t max_src = (src_width > src_height) ? src_width : src_height;
    uint64_t out_w = src_width;
    uint64_t out_h = src_height;
    if (max_src > max_edge_px) {
        out_w = ((uint64_t)src_width * (uint64_t)max_edge_px) / (uint64_t)max_src;
        out_h = ((uint64_t)src_height * (uint64_t)max_edge_px) / (uint64_t)max_src;
        if (out_w == 0u) out_w = 1u;
        if (out_h == 0u) out_h = 1u;
    }
    return out_w * out_h * 4u; /* RGBA8888 */
}
