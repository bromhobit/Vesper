/* SPDX-License-Identifier: MPL-2.0 */
/* Host C11 tests for VESPER Performance & Thermal Policy Core. */

#include "../Core/vesper_perf_policy.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

static void test_all_modes_invariants(void) {
    uint32_t prev_mem = UINT32_MAX;
    uint32_t prev_dl = UINT32_MAX;
    for (int m = 0; m <= 4; ++m) {
        vperf_profile_t p = vperf_base_profile((vesper_perf_mode_t)m);
        assert((int)p.requested_mode == m);
        assert((int)p.effective_mode == m);
        assert(p.max_fps >= 15u && p.max_fps <= 60u);
        assert(p.max_concurrent_downloads >= 1u && p.max_concurrent_downloads <= 4u);
        assert(p.max_concurrent_image_decodes >= 1u && p.max_concurrent_image_decodes <= 4u);
        assert(p.queue_capacity_per_lane >= 8u);
        assert(p.memory_cache_budget_mb <= prev_mem);
        assert(p.max_concurrent_downloads <= prev_dl);
        assert(p.use_hardware_videotoolbox == true);
        assert(p.prefer_amoled_true_black == true);
        assert(vperf_mode_name((vesper_perf_mode_t)m) != NULL);
        assert(vperf_mode_name_ru((vesper_perf_mode_t)m) != NULL);
        prev_mem = p.memory_cache_budget_mb;
        prev_dl = p.max_concurrent_downloads;
    }
    vperf_profile_t bad = vperf_base_profile((vesper_perf_mode_t)99);
    assert(bad.effective_mode == VESPER_PERF_BALANCED);
}

static void test_thermal_and_lpm_escalation(void) {
    vperf_runtime_signals_t sig;
    memset(&sig, 0, sizeof(sig));

    sig.thermal = VPERF_THERMAL_FAIR;
    vperf_profile_t fair = vperf_resolve_profile(VESPER_PERF_PERFORMANCE, &sig);
    assert(fair.effective_mode == VESPER_PERF_BALANCED);
    assert(!fair.allow_video_autoplay);
    assert(fair.max_concurrent_downloads <= 2u);

    sig.thermal = VPERF_THERMAL_SERIOUS;
    vperf_profile_t serious = vperf_resolve_profile(VESPER_PERF_PERFORMANCE, &sig);
    assert(serious.effective_mode == VESPER_PERF_THERMAL_PROTECTION);
    assert(serious.max_fps == 24u);
    assert(!serious.allow_background_indexing);

    sig.thermal = VPERF_THERMAL_CRITICAL;
    vperf_profile_t crit = vperf_resolve_profile(VESPER_PERF_PERFORMANCE, &sig);
    assert(crit.effective_mode == VESPER_PERF_THERMAL_PROTECTION);
    assert(crit.max_fps == 15u);
    assert(crit.memory_cache_budget_mb <= 32u);

    memset(&sig, 0, sizeof(sig));
    sig.low_power_mode = true;
    vperf_profile_t lpm = vperf_resolve_profile(VESPER_PERF_PERFORMANCE, &sig);
    assert(lpm.effective_mode == VESPER_PERF_BATTERY_SAVER);
    assert(!lpm.allow_blur_effects);
}

static void test_memory_pressure_and_eviction(void) {
    vperf_runtime_signals_t sig;
    memset(&sig, 0, sizeof(sig));
    sig.memory_pressure = VPERF_MEM_CRITICAL;
    vperf_profile_t p = vperf_resolve_profile(VESPER_PERF_PERFORMANCE, &sig);
    assert(p.memory_cache_budget_mb <= 24u);
    assert(p.disk_prefetch_budget_mb == 0u);
    assert(!p.allow_background_indexing);

    uint32_t evict = vperf_eviction_target_mb(160u, &p, VPERF_MEM_CRITICAL);
    assert(evict >= 136u);
    assert(vperf_eviction_target_mb(0u, &p, VPERF_MEM_CRITICAL) == 0u);
    assert(vperf_eviction_target_mb(100u, NULL, VPERF_MEM_CRITICAL) == 0u);
}

static void test_rust_ceiling_merge(void) {
    vperf_profile_t p = vperf_base_profile(VESPER_PERF_PERFORMANCE);
    vesper_perf_profile_t rust;
    memset(&rust, 0, sizeof(rust));
    rust.mode = VESPER_PERF_BATTERY_SAVER;
    rust.max_concurrent_downloads = 2u;
    rust.max_prefetch_items = 20u;
    rust.cache_budget_mb = 64u;
    rust.max_fps = 30u;
    rust.enable_animations = 0u;
    rust.enable_blur_effects = 0u;
    rust.enable_autoplay_video = 0u;
    rust.enable_background_indexing = 0u;
    rust.sqlite_batch_size = 50u;

    vperf_apply_rust_ceiling(&p, &rust);
    assert(p.max_concurrent_downloads == 2u);
    assert(p.prefetch_message_window == 20u);
    assert(p.memory_cache_budget_mb == 64u);
    assert(p.max_fps == 30u);
    assert(p.animation_duration_scale_pct == 0u);
    assert(!p.allow_blur_effects);
    assert(!p.allow_video_autoplay);
    assert(!p.allow_background_indexing);
    assert(p.sqlite_batch_max_rows == 50u);
}

static void test_bounded_queue_backpressure(void) {
    vperf_profile_t p = vperf_base_profile(VESPER_PERF_ULTRA_LIGHT);
    assert(vperf_should_accept_work(0u, 0u, &p));
    assert(!vperf_should_accept_work(0u, p.queue_capacity_per_lane, &p));
    assert(!vperf_should_accept_work(UINT32_MAX, 1u, &p));
    assert(!vperf_should_accept_work(0u, 0u, NULL));
}

static void test_cellular_and_background(void) {
    vperf_runtime_signals_t sig;
    memset(&sig, 0, sizeof(sig));
    sig.on_cellular = true;
    vperf_profile_t cell = vperf_resolve_profile(VESPER_PERF_BALANCED, &sig);
    assert(cell.disk_prefetch_budget_mb == 0u);
    assert(!cell.allow_video_autoplay);

    sig.app_in_background = true;
    vperf_profile_t bg = vperf_resolve_profile(VESPER_PERF_PERFORMANCE, &sig);
    assert(bg.max_fps == 15u);
    assert(!bg.allow_blur_effects);
    assert(bg.background_qos == VPERF_QOS_BACKGROUND);
}

int main(void) {
    test_all_modes_invariants();
    test_thermal_and_lpm_escalation();
    test_memory_pressure_and_eviction();
    test_rust_ceiling_merge();
    test_bounded_queue_backpressure();
    test_cellular_and_background();
    printf("vesper_perf_policy host tests: ALL PASSED (6/6)\n");
    return 0;
}
