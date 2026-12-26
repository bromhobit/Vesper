// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper Media — Pure C11 Bounded Media Policy & LRU Cache Budget Helper (Linux-testable)

#ifndef VESPER_MEDIA_POLICY_C_H
#define VESPER_MEDIA_POLICY_C_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum VesperMediaPresetC {
    VESPER_MEDIA_DATA_SAVER = 0,
    VESPER_MEDIA_BALANCED = 1,
    VESPER_MEDIA_HIGH = 2,
    VESPER_MEDIA_ORIGINAL = 3,
} VesperMediaPresetC;

typedef struct VesperMediaBudgetC {
    uint32_t max_height_px;
    uint32_t max_image_edge_px;
    uint32_t cache_limit_mb;
    uint32_t preload_neighbors;
    uint32_t max_concurrent_downloads;
    bool autoplay_video_wifi;
    bool autoplay_video_cellular;
    bool autoplay_gifs;
    bool hardware_decode_preferred;
    bool strip_exif_on_send;
} VesperMediaBudgetC;

void vesper_media_compute_budget(
    VesperMediaPresetC preset,
    bool thermal_throttled,
    bool memory_warning,
    VesperMediaBudgetC *out_budget
);

/* Estimates decoded RGBA8888 bitmap size in bytes with downsampling cap. */
uint64_t vesper_media_estimate_bitmap_bytes(
    uint32_t src_width,
    uint32_t src_height,
    uint32_t max_edge_px
);

#ifdef __cplusplus
}
#endif

#endif /* VESPER_MEDIA_POLICY_C_H */
