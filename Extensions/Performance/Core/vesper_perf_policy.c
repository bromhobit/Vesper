/* SPDX-License-Identifier: MPL-2.0 */
/* VESPER — Deterministic Performance & Thermal Policy Core (Pure C11) */

#include "vesper_perf_policy.h"

#include <string.h>

static vesper_perf_mode_t clamp_mode(vesper_perf_mode_t mode) {
    if ((int)mode < (int)VESPER_PERF_PERFORMANCE ||
        (int)mode > (int)VESPER_PERF_THERMAL_PROTECTION) {
        return VESPER_PERF_BALANCED;
    }
    return mode;
}

static uint32_t min_u32(uint32_t a, uint32_t b) {
    return (a < b) ? a : b;
}

vperf_profile_t vperf_base_profile(vesper_perf_mode_t mode) {
    vesper_perf_mode_t m = clamp_mode(mode);
    vperf_profile_t p;
    memset(&p, 0, sizeof(p));
    p.requested_mode = m;
    p.effective_mode = m;

    switch (m) {
        case VESPER_PERF_PERFORMANCE:
            p.max_fps = 60u;
            p.animation_duration_scale_pct = 100u;
            p.allow_blur_effects = true;
            p.allow_parallax_effects = true;
            p.allow_sticker_autoplay = true;
            p.allow_gif_autoplay = true;
            p.allow_video_autoplay = true;
            p.prefer_amoled_true_black = true;

            p.max_concurrent_downloads = 4u;
            p.max_concurrent_image_decodes = 4u;
            p.max_concurrent_search_tasks = 2u;
            p.queue_capacity_per_lane = 64u;
            p.background_qos = VPERF_QOS_UTILITY;
            p.media_qos = VPERF_QOS_USER_INITIATED;

            p.memory_cache_budget_mb = 192u;
            p.thumbnail_cache_budget_mb = 96u;
            p.disk_prefetch_budget_mb = 256u;
            p.cache_trim_target_pct = 25u;

            p.sqlite_batch_max_rows = 256u;
            p.sqlite_batch_flush_ms = 50u;
            p.sqlite_wal_autocheckpoint = 2000u;
            p.sqlite_use_mmap = true;
            p.sqlite_mmap_size_mb = 64u;

            p.use_hardware_videotoolbox = true;
            p.max_decode_dimension_px = 2048u;
            p.enable_metal_shader_prewarm = true;
            p.enable_coreimage_gpu = true;
            p.enable_accelerate_simd = true;
            p.av_prefers_low_power_audio = false;
            p.prefetch_message_window = 80u;
            p.allow_background_indexing = true;
            p.allow_prefetch_on_cellular = true;
            break;

        case VESPER_PERF_BALANCED:
            p.max_fps = 60u;
            p.animation_duration_scale_pct = 90u;
            p.allow_blur_effects = true;
            p.allow_parallax_effects = false;
            p.allow_sticker_autoplay = true;
            p.allow_gif_autoplay = true;
            p.allow_video_autoplay = false;
            p.prefer_amoled_true_black = true;

            p.max_concurrent_downloads = 3u;
            p.max_concurrent_image_decodes = 3u;
            p.max_concurrent_search_tasks = 2u;
            p.queue_capacity_per_lane = 48u;
            p.background_qos = VPERF_QOS_UTILITY;
            p.media_qos = VPERF_QOS_DEFAULT;

            p.memory_cache_budget_mb = 128u;
            p.thumbnail_cache_budget_mb = 64u;
            p.disk_prefetch_budget_mb = 128u;
            p.cache_trim_target_pct = 35u;

            p.sqlite_batch_max_rows = 128u;
            p.sqlite_batch_flush_ms = 120u;
            p.sqlite_wal_autocheckpoint = 1000u;
            p.sqlite_use_mmap = true;
            p.sqlite_mmap_size_mb = 32u;

            p.use_hardware_videotoolbox = true;
            p.max_decode_dimension_px = 1600u;
            p.enable_metal_shader_prewarm = true;
            p.enable_coreimage_gpu = true;
            p.enable_accelerate_simd = true;
            p.av_prefers_low_power_audio = true;
            p.prefetch_message_window = 48u;
            p.allow_background_indexing = true;
            p.allow_prefetch_on_cellular = false;
            break;

        case VESPER_PERF_BATTERY_SAVER:
            p.max_fps = 30u;
            p.animation_duration_scale_pct = 50u;
            p.allow_blur_effects = false;
            p.allow_parallax_effects = false;
            p.allow_sticker_autoplay = false;
            p.allow_gif_autoplay = false;
            p.allow_video_autoplay = false;
            p.prefer_amoled_true_black = true;

            p.max_concurrent_downloads = 2u;
            p.max_concurrent_image_decodes = 2u;
            p.max_concurrent_search_tasks = 1u;
            p.queue_capacity_per_lane = 24u;
            p.background_qos = VPERF_QOS_BACKGROUND;
            p.media_qos = VPERF_QOS_UTILITY;

            p.memory_cache_budget_mb = 80u;
            p.thumbnail_cache_budget_mb = 40u;
            p.disk_prefetch_budget_mb = 48u;
            p.cache_trim_target_pct = 50u;

            p.sqlite_batch_max_rows = 64u;
            p.sqlite_batch_flush_ms = 250u;
            p.sqlite_wal_autocheckpoint = 500u;
            p.sqlite_use_mmap = true;
            p.sqlite_mmap_size_mb = 16u;

            p.use_hardware_videotoolbox = true;
            p.max_decode_dimension_px = 1125u; /* iPhone 11 Pro width */
            p.enable_metal_shader_prewarm = false;
            p.enable_coreimage_gpu = false;
            p.enable_accelerate_simd = true;
            p.av_prefers_low_power_audio = true;
            p.prefetch_message_window = 24u;
            p.allow_background_indexing = false;
            p.allow_prefetch_on_cellular = false;
            break;

        case VESPER_PERF_ULTRA_LIGHT:
            p.max_fps = 30u;
            p.animation_duration_scale_pct = 0u;
            p.allow_blur_effects = false;
            p.allow_parallax_effects = false;
            p.allow_sticker_autoplay = false;
            p.allow_gif_autoplay = false;
            p.allow_video_autoplay = false;
            p.prefer_amoled_true_black = true;

            p.max_concurrent_downloads = 1u;
            p.max_concurrent_image_decodes = 1u;
            p.max_concurrent_search_tasks = 1u;
            p.queue_capacity_per_lane = 16u;
            p.background_qos = VPERF_QOS_BACKGROUND;
            p.media_qos = VPERF_QOS_BACKGROUND;

            p.memory_cache_budget_mb = 48u;
            p.thumbnail_cache_budget_mb = 24u;
            p.disk_prefetch_budget_mb = 16u;
            p.cache_trim_target_pct = 65u;

            p.sqlite_batch_max_rows = 32u;
            p.sqlite_batch_flush_ms = 500u;
            p.sqlite_wal_autocheckpoint = 250u;
            p.sqlite_use_mmap = false;
            p.sqlite_mmap_size_mb = 0u;

            p.use_hardware_videotoolbox = true;
            p.max_decode_dimension_px = 750u;
            p.enable_metal_shader_prewarm = false;
            p.enable_coreimage_gpu = false;
            p.enable_accelerate_simd = true;
            p.av_prefers_low_power_audio = true;
            p.prefetch_message_window = 12u;
            p.allow_background_indexing = false;
            p.allow_prefetch_on_cellular = false;
            break;

        case VESPER_PERF_THERMAL_PROTECTION:
            p.max_fps = 24u;
            p.animation_duration_scale_pct = 0u;
            p.allow_blur_effects = false;
            p.allow_parallax_effects = false;
            p.allow_sticker_autoplay = false;
            p.allow_gif_autoplay = false;
            p.allow_video_autoplay = false;
            p.prefer_amoled_true_black = true;

            p.max_concurrent_downloads = 1u;
            p.max_concurrent_image_decodes = 1u;
            p.max_concurrent_search_tasks = 1u;
            p.queue_capacity_per_lane = 12u;
            p.background_qos = VPERF_QOS_BACKGROUND;
            p.media_qos = VPERF_QOS_BACKGROUND;

            p.memory_cache_budget_mb = 48u;
            p.thumbnail_cache_budget_mb = 20u;
            p.disk_prefetch_budget_mb = 0u;
            p.cache_trim_target_pct = 75u;

            p.sqlite_batch_max_rows = 24u;
            p.sqlite_batch_flush_ms = 750u;
            p.sqlite_wal_autocheckpoint = 200u;
            p.sqlite_use_mmap = false;
            p.sqlite_mmap_size_mb = 0u;

            p.use_hardware_videotoolbox = true;
            p.max_decode_dimension_px = 640u;
            p.enable_metal_shader_prewarm = false;
            p.enable_coreimage_gpu = false;
            p.enable_accelerate_simd = true;
            p.av_prefers_low_power_audio = true;
            p.prefetch_message_window = 8u;
            p.allow_background_indexing = false;
            p.allow_prefetch_on_cellular = false;
            break;
    }

    return p;
}

vperf_profile_t vperf_resolve_profile(vesper_perf_mode_t requested_mode,
                                      const vperf_runtime_signals_t *signals) {
    vesper_perf_mode_t req = clamp_mode(requested_mode);
    vperf_profile_t p = vperf_base_profile(req);

    if (signals == NULL) {
        return p;
    }

    /* 1. Thermal escalation takes highest priority to protect A13 SoC & battery. */
    if (signals->thermal >= VPERF_THERMAL_CRITICAL) {
        vperf_profile_t tp = vperf_base_profile(VESPER_PERF_THERMAL_PROTECTION);
        tp.requested_mode = req;
        tp.max_fps = 15u;
        tp.memory_cache_budget_mb = min_u32(tp.memory_cache_budget_mb, 32u);
        tp.cache_trim_target_pct = 85u;
        p = tp;
    } else if (signals->thermal == VPERF_THERMAL_SERIOUS) {
        vperf_profile_t tp = vperf_base_profile(VESPER_PERF_THERMAL_PROTECTION);
        tp.requested_mode = req;
        p = tp;
    } else if (signals->thermal == VPERF_THERMAL_FAIR) {
        if (p.effective_mode == VESPER_PERF_PERFORMANCE) {
            p = vperf_base_profile(VESPER_PERF_BALANCED);
            p.requested_mode = req;
        }
        p.allow_video_autoplay = false;
        p.allow_parallax_effects = false;
        p.max_concurrent_downloads = min_u32(p.max_concurrent_downloads, 2u);
        p.max_concurrent_image_decodes = min_u32(p.max_concurrent_image_decodes, 2u);
    }

    /* 2. iOS Low Power Mode forces at least BATTERY_SAVER envelope. */
    if (signals->low_power_mode &&
        (int)p.effective_mode < (int)VESPER_PERF_BATTERY_SAVER) {
        vperf_profile_t bs = vperf_base_profile(VESPER_PERF_BATTERY_SAVER);
        bs.requested_mode = req;
        p = bs;
    }

    /* 3. Memory pressure immediately tightens budgets without waiting for mode change. */
    if (signals->memory_pressure == VPERF_MEM_CRITICAL) {
        p.memory_cache_budget_mb = min_u32(p.memory_cache_budget_mb, 24u);
        p.thumbnail_cache_budget_mb = min_u32(p.thumbnail_cache_budget_mb, 12u);
        p.disk_prefetch_budget_mb = 0u;
        p.prefetch_message_window = min_u32(p.prefetch_message_window, 8u);
        p.cache_trim_target_pct = 85u;
        p.allow_background_indexing = false;
        p.max_concurrent_image_decodes = 1u;
    } else if (signals->memory_pressure == VPERF_MEM_WARNING) {
        p.memory_cache_budget_mb = min_u32(p.memory_cache_budget_mb, 48u);
        p.thumbnail_cache_budget_mb = min_u32(p.thumbnail_cache_budget_mb, 24u);
        p.disk_prefetch_budget_mb = min_u32(p.disk_prefetch_budget_mb, 16u);
        p.cache_trim_target_pct = (p.cache_trim_target_pct > 60u) ? p.cache_trim_target_pct : 60u;
        p.allow_background_indexing = false;
    }

    /* 4. Cellular / background constraints */
    if (signals->on_cellular && !p.allow_prefetch_on_cellular) {
        p.disk_prefetch_budget_mb = 0u;
        p.allow_video_autoplay = false;
    }

    if (signals->app_in_background) {
        p.max_fps = 15u;
        p.allow_blur_effects = false;
        p.allow_sticker_autoplay = false;
        p.allow_gif_autoplay = false;
        p.allow_video_autoplay = false;
        p.max_concurrent_image_decodes = 1u;
        p.background_qos = VPERF_QOS_BACKGROUND;
    }

    return p;
}

void vperf_apply_rust_ceiling(vperf_profile_t *profile,
                              const vesper_perf_profile_t *rust_profile) {
    if (profile == NULL || rust_profile == NULL) {
        return;
    }
    if (rust_profile->max_concurrent_downloads > 0u) {
        profile->max_concurrent_downloads =
            min_u32(profile->max_concurrent_downloads, rust_profile->max_concurrent_downloads);
    }
    if (rust_profile->max_prefetch_items > 0u) {
        profile->prefetch_message_window =
            min_u32(profile->prefetch_message_window, rust_profile->max_prefetch_items);
    }
    if (rust_profile->cache_budget_mb > 0u) {
        profile->memory_cache_budget_mb =
            min_u32(profile->memory_cache_budget_mb, rust_profile->cache_budget_mb);
    }
    if (rust_profile->max_fps > 0u) {
        profile->max_fps = min_u32(profile->max_fps, rust_profile->max_fps);
    }
    if (rust_profile->sqlite_batch_size > 0u) {
        profile->sqlite_batch_max_rows =
            min_u32(profile->sqlite_batch_max_rows, rust_profile->sqlite_batch_size);
    }
    if (rust_profile->enable_animations == 0u) {
        profile->animation_duration_scale_pct = 0u;
    }
    if (rust_profile->enable_blur_effects == 0u) {
        profile->allow_blur_effects = false;
    }
    if (rust_profile->enable_autoplay_video == 0u) {
        profile->allow_video_autoplay = false;
    }
    if (rust_profile->enable_background_indexing == 0u) {
        profile->allow_background_indexing = false;
    }
}

uint32_t vperf_eviction_target_mb(uint32_t current_usage_mb,
                                  const vperf_profile_t *profile,
                                  vperf_memory_pressure_t pressure) {
    if (current_usage_mb == 0u || profile == NULL) {
        return 0u;
    }
    uint32_t over_budget = 0u;
    if (current_usage_mb > profile->memory_cache_budget_mb) {
        over_budget = current_usage_mb - profile->memory_cache_budget_mb;
    }
    uint32_t pressure_evict = 0u;
    if (pressure == VPERF_MEM_CRITICAL) {
        pressure_evict = (current_usage_mb * 85u) / 100u;
    } else if (pressure == VPERF_MEM_WARNING) {
        uint32_t pct = (profile->cache_trim_target_pct > 50u) ? profile->cache_trim_target_pct : 50u;
        pressure_evict = (current_usage_mb * pct) / 100u;
    }
    return (over_budget > pressure_evict) ? over_budget : pressure_evict;
}

bool vperf_should_accept_work(uint32_t in_flight,
                              uint32_t queued,
                              const vperf_profile_t *profile) {
    if (profile == NULL) {
        return false;
    }
    if (queued >= profile->queue_capacity_per_lane) {
        return false;
    }
    if (in_flight >= UINT32_MAX - queued) {
        return false;
    }
    return (in_flight + queued) < (profile->queue_capacity_per_lane + profile->max_concurrent_downloads);
}

const char *vperf_mode_name(vesper_perf_mode_t mode) {
    switch (clamp_mode(mode)) {
        case VESPER_PERF_PERFORMANCE:        return "PERFORMANCE";
        case VESPER_PERF_BALANCED:           return "BALANCED";
        case VESPER_PERF_BATTERY_SAVER:      return "BATTERY_SAVER";
        case VESPER_PERF_ULTRA_LIGHT:        return "ULTRA_LIGHT";
        case VESPER_PERF_THERMAL_PROTECTION: return "THERMAL_PROTECTION";
    }
    return "BALANCED";
}

const char *vperf_mode_name_ru(vesper_perf_mode_t mode) {
    switch (clamp_mode(mode)) {
        case VESPER_PERF_PERFORMANCE:        return "Производительность";
        case VESPER_PERF_BALANCED:           return "Баланс";
        case VESPER_PERF_BATTERY_SAVER:      return "Энергосбережение";
        case VESPER_PERF_ULTRA_LIGHT:        return "Ультралёгкий";
        case VESPER_PERF_THERMAL_PROTECTION: return "Термозащита";
    }
    return "Баланс";
}
