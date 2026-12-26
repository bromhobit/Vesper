/* SPDX-License-Identifier: MPL-2.0 */
/* VESPER — Deterministic Performance & Thermal Policy Core (Pure C11)
 *
 * Target: iPhone 11 Pro (iPhone12,3, A13 Bionic: 2P+4E cores, 4 GB RAM, OLED 60 Hz, iOS 18.5).
 * Binds directly to RustCore/vesper-ffi/include/vesper_ffi.h (ABI v1) for `vesper_perf_mode_t`
 * without duplicating shared enums or colliding with `vesper_perf_profile_t`.
 * Zero WebKit, zero @available, zero telemetry, zero dynamic allocation.
 */

#ifndef VESPER_PERF_POLICY_H
#define VESPER_PERF_POLICY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "vesper_ffi.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Matches NSProcessInfoThermalState (0..3) */
typedef enum vperf_thermal_level {
    VPERF_THERMAL_NOMINAL  = 0,
    VPERF_THERMAL_FAIR     = 1,
    VPERF_THERMAL_SERIOUS  = 2,
    VPERF_THERMAL_CRITICAL = 3
} vperf_thermal_level_t;

/* Matches DispatchSource.MemoryPressureEvent tiers */
typedef enum vperf_memory_pressure {
    VPERF_MEM_NORMAL   = 0,
    VPERF_MEM_WARNING  = 1,
    VPERF_MEM_CRITICAL = 2
} vperf_memory_pressure_t;

/* Matches dispatch_qos_class_t semantic tiers (mapped in Swift/ObjC) */
typedef enum vperf_qos_tier {
    VPERF_QOS_BACKGROUND     = 0,
    VPERF_QOS_UTILITY        = 1,
    VPERF_QOS_DEFAULT        = 2,
    VPERF_QOS_USER_INITIATED = 3
} vperf_qos_tier_t;

/* Extended iOS-side tuning profile for A13 Bionic (4 GB RAM, OLED 60 Hz) */
typedef struct vperf_profile {
    vesper_perf_mode_t requested_mode;
    vesper_perf_mode_t effective_mode;

    /* Frame pacing & OLED / UI animation policy */
    uint32_t max_fps;                      /* 15..60 (A13 OLED ceiling = 60 Hz) */
    uint32_t animation_duration_scale_pct; /* 0..100 (0 = disable non-essential) */
    bool     allow_blur_effects;
    bool     allow_parallax_effects;
    bool     allow_sticker_autoplay;
    bool     allow_gif_autoplay;
    bool     allow_video_autoplay;
    bool     prefer_amoled_true_black;

    /* Bounded GCD queues & concurrency */
    uint32_t max_concurrent_downloads;     /* 1..4 */
    uint32_t max_concurrent_image_decodes; /* 1..4 */
    uint32_t max_concurrent_search_tasks;  /* 1..2 */
    uint32_t queue_capacity_per_lane;      /* Bounded backpressure queue depth */
    vperf_qos_tier_t background_qos;
    vperf_qos_tier_t media_qos;

    /* Memory & cache budgets (MB; stays well inside A13 Jetsam headroom) */
    uint32_t memory_cache_budget_mb;       /* In-memory decoded image/message cache */
    uint32_t thumbnail_cache_budget_mb;    /* Compressed thumbnail pool */
    uint32_t disk_prefetch_budget_mb;      /* Speculative ahead-of-scroll prefetch */
    uint32_t cache_trim_target_pct;        /* % of in-memory cache to evict on pressure */

    /* SQLite batching policy (Postbox / RustCore local index & caches) */
    uint32_t sqlite_batch_max_rows;        /* Max mutations per transaction */
    uint32_t sqlite_batch_flush_ms;        /* Max delay before flushing pending batch */
    uint32_t sqlite_wal_autocheckpoint;    /* Pages before passive WAL checkpoint */
    bool     sqlite_use_mmap;              /* Conservative mmap <= 64 MB */
    uint32_t sqlite_mmap_size_mb;          /* 0 if disabled */

    /* Media, GPU & Apple framework tuning */
    bool     use_hardware_videotoolbox;    /* Prefer H.264/HEVC HW decode over SW */
    uint32_t max_decode_dimension_px;      /* ImageIO downsample ceiling */
    bool     enable_metal_shader_prewarm;  /* Prewarm UI/media Metal pipelines lazily */
    bool     enable_coreimage_gpu;         /* CIContext hardware vs software/skip */
    bool     enable_accelerate_simd;       /* vImage/vDSP fast path for thumbs & wave */
    bool     av_prefers_low_power_audio;   /* Larger IO buffer / lower wakeups */
    uint32_t prefetch_message_window;      /* Number of nearby messages to warm */
    bool     allow_background_indexing;    /* Pause vesper-indexer under load/heat */
    bool     allow_prefetch_on_cellular;   /* Respect energy/data saving */
} vperf_profile_t;

typedef struct vperf_runtime_signals {
    vperf_thermal_level_t   thermal;
    vperf_memory_pressure_t memory_pressure;
    bool                    low_power_mode;
    bool                    on_battery;
    bool                    on_cellular;
    bool                    app_in_background;
} vperf_runtime_signals_t;

/* Pure deterministic profile lookup for a single mode (no runtime overrides). */
vperf_profile_t vperf_base_profile(vesper_perf_mode_t mode);

/* Computes effective profile applying thermal, memory pressure, Low Power Mode,
 * cellular, and background state overrides cleanly and deterministically. */
vperf_profile_t vperf_resolve_profile(vesper_perf_mode_t requested_mode,
                                      const vperf_runtime_signals_t *signals);

/* Merges a RustCore `vesper_perf_profile_t` ceiling into an extended `vperf_profile_t`
 * so iOS runtime budgets never exceed RustCore policy limits. */
void vperf_apply_rust_ceiling(vperf_profile_t *profile,
                              const vesper_perf_profile_t *rust_profile);

/* Computes how many MB must be evicted immediately given current usage. */
uint32_t vperf_eviction_target_mb(uint32_t current_usage_mb,
                                  const vperf_profile_t *profile,
                                  vperf_memory_pressure_t pressure);

/* Returns true if a new task should be accepted into a bounded lane. */
bool vperf_should_accept_work(uint32_t in_flight,
                              uint32_t queued,
                              const vperf_profile_t *profile);

/* Static ASCII and Russian UTF-8 labels (never NULL). */
const char *vperf_mode_name(vesper_perf_mode_t mode);
const char *vperf_mode_name_ru(vesper_perf_mode_t mode);

#ifdef __cplusplus
}
#endif

#endif /* VESPER_PERF_POLICY_H */
