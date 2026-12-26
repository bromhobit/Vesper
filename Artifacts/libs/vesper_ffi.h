/*
 * VESPER — Independent Telegram iOS Client
 * Shared RustCore C FFI Contract (ABI v1)
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 *
 * Pure C header compatible with C11, C++20, Objective-C (ARC), Objective-C++,
 * and Swift (via module.modulemap). All string inputs are UTF-8, NUL-terminated,
 * and may be NULL (handled safely; security checks fail closed).
 *
 * Zero custom cryptography: Telegram MTProto remains in upstream MTProtoKit.
 * Zero secrets stored or logged. Zero panics cross the FFI boundary.
 */

#ifndef VESPER_FFI_H
#define VESPER_FFI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define VESPER_FFI_ABI_VERSION 1u
#define VESPER_MAX_URL_LEN 8192u
#define VESPER_MAX_DOMAIN_LEN 256u
#define VESPER_MAX_SCHEME_LEN 32u
#define VESPER_MAX_TEXT_LEN 1024u
#define VESPER_MAX_REASON_LEN 160u
#define VESPER_MAX_SEARCH_RESULTS 64u

/* Policy decisions (shared contract) */
typedef enum vesper_decision {
    VESPER_DECISION_ALLOW = 0,
    VESPER_DECISION_DENY = 1,
    VESPER_DECISION_REQUIRE_CONFIRMATION = 2,
    VESPER_DECISION_OPEN_EXTERNAL = 3,
    VESPER_DECISION_COPY_ONLY = 4
} vesper_decision_t;

/* Performance modes (shared contract) */
typedef enum vesper_perf_mode {
    VESPER_PERF_PERFORMANCE = 0,
    VESPER_PERF_BALANCED = 1,
    VESPER_PERF_BATTERY_SAVER = 2,
    VESPER_PERF_ULTRA_LIGHT = 3,
    VESPER_PERF_THERMAL_PROTECTION = 4
} vesper_perf_mode_t;

/* Security risk flags (bitmask) */
enum {
    VESPER_SEC_FLAG_NONE = 0u,
    VESPER_SEC_FLAG_RISK_INDICATOR = 1u << 0,
    VESPER_SEC_FLAG_IDN_PUNYCODE = 1u << 1,
    VESPER_SEC_FLAG_HOMOGRAPH = 1u << 2,
    VESPER_SEC_FLAG_BIDI_OVERRIDE = 1u << 3,
    VESPER_SEC_FLAG_USERINFO = 1u << 4,
    VESPER_SEC_FLAG_UNTRUSTED_SCHEME = 1u << 5,
    VESPER_SEC_FLAG_CONTROL_CHARS = 1u << 6,
    VESPER_SEC_FLAG_IP_LITERAL = 1u << 7,
    VESPER_SEC_FLAG_NON_STANDARD_PORT = 1u << 8,
    VESPER_SEC_FLAG_REDIRECT_LIMIT = 1u << 9,
    VESPER_SEC_FLAG_AUTO_OPEN_BLOCKED = 1u << 10,
    VESPER_SEC_FLAG_USER_DENYLIST = 1u << 11,
    VESPER_SEC_FLAG_USER_ALLOWLIST = 1u << 12
};

/* Export formats */
typedef enum vesper_export_format {
    VESPER_EXPORT_HTML = 0,
    VESPER_EXPORT_JSON = 1,
    VESPER_EXPORT_TXT = 2,
    VESPER_EXPORT_PDF = 3
} vesper_export_format_t;

/* Security evaluation request */
typedef struct vesper_link_request {
    const char *url;
    uint8_t user_gesture;
    uint8_t no_webkit_mode;
    uint8_t firefox_d_available;
    uint32_t redirect_depth;
} vesper_link_request_t;

/* Security evaluation result */
typedef struct vesper_link_result {
    vesper_decision_t decision;
    uint32_t flags;
    char normalized_domain[VESPER_MAX_DOMAIN_LEN];
    char normalized_scheme[VESPER_MAX_SCHEME_LEN];
    char reason[VESPER_MAX_REASON_LEN];
} vesper_link_result_t;

/* Effective performance tuning profile */
typedef struct vesper_perf_profile {
    vesper_perf_mode_t mode;
    uint32_t max_concurrent_downloads;
    uint32_t max_prefetch_items;
    uint32_t cache_budget_mb;
    uint32_t max_fps;
    uint8_t enable_animations;
    uint8_t enable_blur_effects;
    uint8_t enable_autoplay_video;
    uint8_t enable_background_indexing;
    uint32_t sqlite_batch_size;
} vesper_perf_profile_t;

/* Cache statistics snapshot */
typedef struct vesper_cache_stats {
    uint64_t entry_count;
    uint64_t current_bytes;
    uint64_t max_bytes;
    uint64_t hit_count;
    uint64_t miss_count;
    uint64_t eviction_count;
} vesper_cache_stats_t;

/* Search hit returned by vesper_search_query */
typedef struct vesper_search_hit {
    uint64_t message_id;
    int64_t chat_id;
    int64_t timestamp_unix;
    float score;
} vesper_search_hit_t;

/* Network rate-limit / backoff decision */
typedef struct vesper_backoff_decision {
    uint8_t should_retry;
    uint64_t wait_ms;
    uint32_t attempt;
} vesper_backoff_decision_t;

/* Session diff summary (authorizations monitor) */
typedef struct vesper_session_diff_summary {
    uint32_t added_count;
    uint32_t removed_count;
    uint32_t suspicious_new_count;
} vesper_session_diff_summary_t;

/* Diagnostics snapshot */
typedef struct vesper_diagnostics_snapshot {
    uint32_t abi_version;
    uint64_t total_link_checks;
    uint64_t total_links_denied;
    uint64_t total_links_confirmed;
    uint64_t total_redactions;
    uint64_t total_downloads_queued;
    uint64_t total_search_queries;
    uint64_t total_exports;
    uint64_t cache_bytes;
    uint64_t cache_entries;
    uint32_t risk_indicator_count;
    uint32_t active_perf_mode;
} vesper_diagnostics_snapshot_t;

/* Opaque thread-safe Vesper RustCore runtime handle */
typedef struct vesper_runtime vesper_runtime_t;

/* ---- ABI & Self-Test ---- */
uint32_t vesper_ffi_abi_version(void);
int32_t vesper_ffi_self_test(void);
const char *vesper_ffi_version_string(void);
const char *vesper_ffi_decision_name(vesper_decision_t decision);
const char *vesper_ffi_perf_mode_name(vesper_perf_mode_t mode);

/* ---- Runtime Lifecycle ---- */
vesper_runtime_t *vesper_runtime_create(uint64_t cache_max_bytes);
void vesper_runtime_destroy(vesper_runtime_t *rt);
void vesper_ffi_string_free(char *s);

/* ---- Security & Link Policy (17 preliminary risk-indicator domains) ---- */
int32_t vesper_security_evaluate_link(const vesper_runtime_t *rt,
                                      const vesper_link_request_t *req,
                                      vesper_link_result_t *out_result);
int32_t vesper_security_is_risk_domain(const char *raw_domain);
size_t vesper_security_risk_domain_count(void);
const char *vesper_security_risk_domain_at(size_t index);
int32_t vesper_security_add_allow_domain(vesper_runtime_t *rt, const char *domain);
int32_t vesper_security_add_deny_domain(vesper_runtime_t *rt, const char *domain);
int32_t vesper_security_clear_user_lists(vesper_runtime_t *rt);
char *vesper_security_redact_secrets(vesper_runtime_t *rt, const char *input);
int32_t vesper_security_diff_sessions(const uint64_t *prev_hashes,
                                      size_t prev_len,
                                      const uint64_t *curr_hashes,
                                      size_t curr_len,
                                      vesper_session_diff_summary_t *out_summary);

/* ---- Performance Mode & Thermal Adaptation ---- */
int32_t vesper_perf_set_mode(vesper_runtime_t *rt, vesper_perf_mode_t mode);
vesper_perf_mode_t vesper_perf_get_mode(const vesper_runtime_t *rt);
int32_t vesper_perf_get_profile(vesper_perf_mode_t mode,
                                uint8_t thermal_state,
                                uint8_t low_power_mode,
                                vesper_perf_profile_t *out_profile);

/* ---- Bounded LRU Cache ---- */
int32_t vesper_cache_put(vesper_runtime_t *rt,
                         const char *key,
                         const uint8_t *data,
                         size_t data_len,
                         uint64_t ttl_secs);
int32_t vesper_cache_get(const vesper_runtime_t *rt,
                         const char *key,
                         uint8_t *out_buf,
                         size_t out_cap,
                         size_t *out_len);
int32_t vesper_cache_trim_to_ratio(vesper_runtime_t *rt, uint32_t keep_percent);
int32_t vesper_cache_clear(vesper_runtime_t *rt);
int32_t vesper_cache_get_stats(const vesper_runtime_t *rt, vesper_cache_stats_t *out_stats);

/* ---- Bounded Search Index & Query ---- */
int32_t vesper_search_index_message(vesper_runtime_t *rt,
                                    uint64_t message_id,
                                    int64_t chat_id,
                                    int64_t timestamp_unix,
                                    const char *text);
int32_t vesper_search_remove_message(vesper_runtime_t *rt, uint64_t message_id);
size_t vesper_search_query(const vesper_runtime_t *rt,
                           const char *query,
                           int64_t chat_filter_or_zero,
                           vesper_search_hit_t *out_hits,
                           size_t max_hits);

/* ---- Storage Deduplication & Quota ---- */
uint64_t vesper_storage_hash_bytes(const uint8_t *data, size_t data_len);
int32_t vesper_storage_quota_exceeded(uint64_t current_bytes, uint64_t max_bytes);

/* ---- Bounded Download Queue ---- */
int32_t vesper_downloads_enqueue(vesper_runtime_t *rt,
                                 uint64_t item_id,
                                 const char *filename,
                                 uint64_t expected_bytes,
                                 uint8_t priority);
int32_t vesper_downloads_cancel(vesper_runtime_t *rt, uint64_t item_id);
size_t vesper_downloads_pending_count(const vesper_runtime_t *rt);

/* ---- Network Rate-Limit / FLOOD_WAIT Backoff (NO custom crypto) ---- */
int32_t vesper_network_eval_flood_wait(uint32_t flood_wait_secs,
                                       uint32_t attempt,
                                       uint32_t max_attempts,
                                       vesper_backoff_decision_t *out_decision);

/* ---- Export (HTML / JSON / TXT / PDF) ---- */
char *vesper_export_messages_json(vesper_runtime_t *rt,
                                  const char *chat_title,
                                  const uint64_t *ids,
                                  const int64_t *timestamps,
                                  const char *const *senders,
                                  const char *const *bodies,
                                  size_t count,
                                  vesper_export_format_t format);

/* ---- Diagnostics ---- */
int32_t vesper_diagnostics_get_snapshot(const vesper_runtime_t *rt,
                                        vesper_diagnostics_snapshot_t *out_snapshot);

/* ---- Stage 3 & Stage 4 Extensions (backwards-compatible ABI v1 additions) ---- */

/* Alias returning ABI version (matches vesper_ffi_abi_version). */
uint32_t vesper_abi_version(void);

/* Frees a heap-allocated UTF-8 C string returned by vesper_*_json functions. */
void vesper_string_free(char *s);

/* Returns JSON metadata describing loaded RustCore crates, ABI, and build mode.
 * Caller must free non-NULL result with vesper_string_free(). */
char *vesper_core_info_json(void);

/* Inspects raw PNG/JPEG(EXIF)/WebP/GIF/MP4/MOV/OGG-Opus bytes without panicking
 * and returns a JSON summary. Caller must free with vesper_string_free(). */
char *vesper_media_inspect_json(const uint8_t *data, size_t data_len);

/* Computes 64-bit perceptual difference hash (dhash64) of RGBA8888 pixels.
 * Returns 0 on invalid/truncated input. */
uint64_t vesper_media_dhash64(const uint8_t *rgba, uint32_t width, uint32_t height);

/* Downscales RGBA8888 pixels into caller-provided out_rgba (size dst_w*dst_h*4).
 * Returns 0 on success, <0 on invalid dims or buffer size. */
int32_t vesper_thumbnail_rgba(const uint8_t *src_rgba,
                              uint32_t src_w,
                              uint32_t src_h,
                              uint32_t dst_w,
                              uint32_t dst_h,
                              uint8_t *out_rgba,
                              size_t out_len);

/* Returns JSON performance/thermal budget for (mode 0..4, thermal_state 0..3).
 * Caller must free non-NULL result with vesper_string_free(). */
char *vesper_perf_budget_json(uint32_t mode, uint8_t thermal_state);

/* Runs a live microbenchmark (URL policy + trigram search + SHA-256 dedup +
 * RGBA thumbnail downscale) and returns measured µs/ops as JSON.
 * Caller must free non-NULL result with vesper_string_free(). */
char *vesper_trigram_bench_json(void);

#ifdef __cplusplus
}
#endif

#endif /* VESPER_FFI_H */
