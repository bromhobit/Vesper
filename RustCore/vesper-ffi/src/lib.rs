//! Panic-free C ABI implementing `include/vesper_ffi.h` (ABI v1).
//!
//! Single umbrella Rust `staticlib` (`libvesper_ffi.a`) combining all Vesper
//! RustCore crates to avoid duplicate `__rustc::rust_begin_unwind` symbols.

use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::ptr;
use std::slice;
use std::sync::atomic::Ordering;
use std::sync::Mutex;

use vesper_cache::LruCache;
use vesper_core::{
    copy_str_to_c_buf, resolve_perf_profile, Decision, PerfMode, VESPER_ABI_VERSION,
};
use vesper_diagnostics::DiagnosticsCounters;
use vesper_downloads::DownloadQueue;
use vesper_export::{export_messages, ExportFormat, ExportMessage};
use vesper_network::eval_flood_wait;
use vesper_search::SearchIndex;
use vesper_security::{
    diff_sessions, is_risk_indicator_domain, redact_secrets, SecurityPolicy,
    PRELIMINARY_RISK_DOMAINS,
};
use vesper_storage::{content_hash, quota_exceeded};

const VESPER_MAX_DOMAIN_LEN: usize = 256;
const VESPER_MAX_SCHEME_LEN: usize = 32;
const VESPER_MAX_REASON_LEN: usize = 160;
const VESPER_DEFAULT_CACHE_BYTES: u64 = 128 * 1024 * 1024;
const VESPER_DEFAULT_SEARCH_DOCS: usize = 100_000;
const VESPER_DEFAULT_DOWNLOAD_CAP: usize = 128;

/// Thread-safe opaque runtime state.
pub struct VesperRuntime {
    security: Mutex<SecurityPolicy>,
    cache: Mutex<LruCache>,
    search: Mutex<SearchIndex>,
    downloads: Mutex<DownloadQueue>,
    diag: DiagnosticsCounters,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct VesperLinkRequest {
    pub url: *const c_char,
    pub user_gesture: u8,
    pub no_webkit_mode: u8,
    pub firefox_d_available: u8,
    pub redirect_depth: u32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct VesperLinkResult {
    pub decision: u32,
    pub flags: u32,
    pub normalized_domain: [u8; VESPER_MAX_DOMAIN_LEN],
    pub normalized_scheme: [u8; VESPER_MAX_SCHEME_LEN],
    pub reason: [u8; VESPER_MAX_REASON_LEN],
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct VesperPerfProfile {
    pub mode: u32,
    pub max_concurrent_downloads: u32,
    pub max_prefetch_items: u32,
    pub cache_budget_mb: u32,
    pub max_fps: u32,
    pub enable_animations: u8,
    pub enable_blur_effects: u8,
    pub enable_autoplay_video: u8,
    pub enable_background_indexing: u8,
    pub sqlite_batch_size: u32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct VesperCacheStats {
    pub entry_count: u64,
    pub current_bytes: u64,
    pub max_bytes: u64,
    pub hit_count: u64,
    pub miss_count: u64,
    pub eviction_count: u64,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct VesperSearchHit {
    pub message_id: u64,
    pub chat_id: i64,
    pub timestamp_unix: i64,
    pub score: f32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct VesperBackoffDecision {
    pub should_retry: u8,
    pub wait_ms: u64,
    pub attempt: u32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct VesperSessionDiffSummary {
    pub added_count: u32,
    pub removed_count: u32,
    pub suspicious_new_count: u32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct VesperDiagnosticsSnapshot {
    pub abi_version: u32,
    pub total_link_checks: u64,
    pub total_links_denied: u64,
    pub total_links_confirmed: u64,
    pub total_redactions: u64,
    pub total_downloads_queued: u64,
    pub total_search_queries: u64,
    pub total_exports: u64,
    pub cache_bytes: u64,
    pub cache_entries: u64,
    pub risk_indicator_count: u32,
    pub active_perf_mode: u32,
}

// SAFETY: caller must pass a valid NUL-terminated UTF-8 string or NULL.
unsafe fn opt_cstr<'a>(ptr: *const c_char) -> Option<&'a str> {
    if ptr.is_null() {
        None
    } else {
        CStr::from_ptr(ptr).to_str().ok()
    }
}

fn to_owned_c(s: &str) -> *mut c_char {
    let cleaned = if s.contains('\0') {
        s.replace('\0', "")
    } else {
        s.to_string()
    };
    CString::new(cleaned)
        .map(CString::into_raw)
        .unwrap_or(ptr::null_mut())
}

// Static NUL-terminated tables for `vesper_security_risk_domain_at`, decision, mode.
static RISK_DOMAINS_C: [&[u8]; 17] = [
    b"iosusclient.icu\0",
    b"hsdjf.top\0",
    b"dgjhsfgh.top\0",
    b"fenlonn.top\0",
    b"selina6y.com\0",
    b"browsing-verify.com\0",
    b"maolon.top\0",
    b"guilonn.top\0",
    b"bbwwddx.com\0",
    b"lovesloop.com\0",
    b"vever3eds.com\0",
    b"vrgrt4t33.com\0",
    b"fgdghj.top\0",
    b"golden-digger.art\0",
    b"hgsfdf.top\0",
    b"vej29d1vaccwiuehfbsbw.com\0",
    b"881dfh.shop\0",
];

#[no_mangle]
pub extern "C" fn vesper_ffi_abi_version() -> u32 {
    VESPER_ABI_VERSION
}

#[no_mangle]
pub extern "C" fn vesper_ffi_version_string() -> *const c_char {
    b"0.1.0\0".as_ptr().cast()
}

#[no_mangle]
pub extern "C" fn vesper_ffi_decision_name(decision: u32) -> *const c_char {
    match Decision::from_u32(decision) {
        Some(Decision::Allow) => b"ALLOW\0".as_ptr().cast(),
        Some(Decision::Deny) => b"DENY\0".as_ptr().cast(),
        Some(Decision::RequireConfirmation) => b"REQUIRE_CONFIRMATION\0".as_ptr().cast(),
        Some(Decision::OpenExternal) => b"OPEN_EXTERNAL\0".as_ptr().cast(),
        Some(Decision::CopyOnly) => b"COPY_ONLY\0".as_ptr().cast(),
        None => b"UNKNOWN\0".as_ptr().cast(),
    }
}

#[no_mangle]
pub extern "C" fn vesper_ffi_perf_mode_name(mode: u32) -> *const c_char {
    match PerfMode::from_u32(mode) {
        Some(PerfMode::Performance) => b"PERFORMANCE\0".as_ptr().cast(),
        Some(PerfMode::Balanced) => b"BALANCED\0".as_ptr().cast(),
        Some(PerfMode::BatterySaver) => b"BATTERY_SAVER\0".as_ptr().cast(),
        Some(PerfMode::UltraLight) => b"ULTRA_LIGHT\0".as_ptr().cast(),
        Some(PerfMode::ThermalProtection) => b"THERMAL_PROTECTION\0".as_ptr().cast(),
        None => b"UNKNOWN\0".as_ptr().cast(),
    }
}

#[no_mangle]
pub extern "C" fn vesper_ffi_self_test() -> i32 {
    catch_unwind(|| {
        let pol = SecurityPolicy::new();
        let bad = pol.evaluate_link("https://iosusclient.icu/x", true, true, true, 0);
        if bad.decision != Decision::Deny {
            return -1;
        }
        if PRELIMINARY_RISK_DOMAINS.len() != 17 {
            return -2;
        }
        let prof = resolve_perf_profile(PerfMode::Performance, 3, false);
        if prof.mode != PerfMode::ThermalProtection {
            return -3;
        }
        let mut cache = LruCache::new(4096);
        if !cache.put("k", b"v", 60) || cache.get("k").is_none() {
            return -4;
        }
        let mut idx = SearchIndex::new(32);
        if !idx.index_message(1, 1, 1, "vesper self test") || idx.query("vesper", None, 4).len() != 1 {
            return -5;
        }
        let bw = eval_flood_wait(7, 0, 3);
        if !bw.should_retry || bw.wait_ms != 7000 {
            return -6;
        }
        // Touch remaining workspace crates cleanly.
        let mut fs = vesper_filters::FilterSet::new();
        fs.add_keyword("spam", false, false);
        if !fs.should_hide("spam post", false) {
            return -7;
        }
        let mp = vesper_media::policy_for_mode(PerfMode::Balanced);
        if mp.max_video_height == 0 {
            return -8;
        }
        let bi = vesper_indexer::BatchIndexer::new(4, 2);
        if bi.pending() != 0 {
            return -9;
        }
        // Stage 2 self-checks: SHA-256 dedup cache, protected export refusal, resumable download.
        let mut cac = vesper_cache::ContentAddressedCache::new(4096);
        let h1 = cac.put_dedup("a", b"abc");
        let h2 = cac.put_dedup("b", b"abc");
        if h1.is_none() || h1 != h2 || cac.stats().dedup_hits != 1 {
            return -10;
        }
        if vesper_export::export_messages_checked("Protected", &[], ExportFormat::Json, true).is_ok() {
            return -11;
        }
        if !vesper_downloads::verify_sha256(
            b"abc",
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
        ) {
            return -12;
        }
        0
    })
    .unwrap_or(-99)
}

#[no_mangle]
pub extern "C" fn vesper_runtime_create(cache_max_bytes: u64) -> *mut VesperRuntime {
    catch_unwind(|| {
        let budget = if cache_max_bytes == 0 {
            VESPER_DEFAULT_CACHE_BYTES
        } else {
            cache_max_bytes
        };
        let rt = Box::new(VesperRuntime {
            security: Mutex::new(SecurityPolicy::new()),
            cache: Mutex::new(LruCache::new(budget)),
            search: Mutex::new(SearchIndex::new(VESPER_DEFAULT_SEARCH_DOCS)),
            downloads: Mutex::new(DownloadQueue::new(VESPER_DEFAULT_DOWNLOAD_CAP)),
            diag: DiagnosticsCounters::new(PerfMode::Balanced as u32),
        });
        Box::into_raw(rt)
    })
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn vesper_runtime_destroy(rt: *mut VesperRuntime) {
    if !rt.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| {
            drop(Box::from_raw(rt));
        }));
    }
}

#[no_mangle]
pub unsafe extern "C" fn vesper_ffi_string_free(s: *mut c_char) {
    if !s.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| {
            drop(CString::from_raw(s));
        }));
    }
}

#[no_mangle]
pub unsafe extern "C" fn vesper_security_evaluate_link(
    rt: *const VesperRuntime,
    req: *const VesperLinkRequest,
    out_result: *mut VesperLinkResult,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(req), Some(out)) = (req.as_ref(), out_result.as_mut()) else {
            return -1;
        };
        let raw_url = opt_cstr(req.url).unwrap_or("");
        let eval = if let Some(runtime) = rt.as_ref() {
            let guard = match runtime.security.lock() {
                Ok(g) => g,
                Err(_) => return -2,
            };
            let ev = guard.evaluate_link(
                raw_url,
                req.user_gesture != 0,
                req.no_webkit_mode != 0,
                req.firefox_d_available != 0,
                req.redirect_depth,
            );
            runtime.diag.inc_link_check(
                ev.decision == Decision::Deny,
                ev.decision == Decision::RequireConfirmation,
            );
            ev
        } else {
            SecurityPolicy::new().evaluate_link(
                raw_url,
                req.user_gesture != 0,
                req.no_webkit_mode != 0,
                req.firefox_d_available != 0,
                req.redirect_depth,
            )
        };

        out.decision = eval.decision as u32;
        out.flags = eval.flags;
        copy_str_to_c_buf(&eval.normalized_domain, &mut out.normalized_domain);
        copy_str_to_c_buf(&eval.normalized_scheme, &mut out.normalized_scheme);
        copy_str_to_c_buf(eval.reason, &mut out.reason);
        0
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_security_is_risk_domain(raw_domain: *const c_char) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(d) = opt_cstr(raw_domain) else {
            return 0;
        };
        i32::from(is_risk_indicator_domain(d))
    }))
    .unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn vesper_security_risk_domain_count() -> usize {
    PRELIMINARY_RISK_DOMAINS.len()
}

#[no_mangle]
pub extern "C" fn vesper_security_risk_domain_at(index: usize) -> *const c_char {
    RISK_DOMAINS_C
        .get(index)
        .map(|s| s.as_ptr().cast())
        .unwrap_or(ptr::null())
}

#[no_mangle]
pub unsafe extern "C" fn vesper_security_add_allow_domain(
    rt: *mut VesperRuntime,
    domain: *const c_char,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(rt), Some(d)) = (rt.as_ref(), opt_cstr(domain)) else {
            return -1;
        };
        let Ok(mut sec) = rt.security.lock() else {
            return -2;
        };
        if sec.add_allow_domain(d) { 0 } else { -1 }
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_security_add_deny_domain(
    rt: *mut VesperRuntime,
    domain: *const c_char,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(rt), Some(d)) = (rt.as_ref(), opt_cstr(domain)) else {
            return -1;
        };
        let Ok(mut sec) = rt.security.lock() else {
            return -2;
        };
        if sec.add_deny_domain(d) { 0 } else { -1 }
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_security_clear_user_lists(rt: *mut VesperRuntime) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(rt) = rt.as_ref() else { return -1 };
        let Ok(mut sec) = rt.security.lock() else {
            return -2;
        };
        sec.clear_user_lists();
        0
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_security_redact_secrets(
    rt: *mut VesperRuntime,
    input: *const c_char,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let raw = opt_cstr(input).unwrap_or("");
        let (clean, count) = redact_secrets(raw);
        if let Some(rt) = rt.as_ref() {
            rt.diag.add_redactions(count);
        }
        to_owned_c(&clean)
    }))
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn vesper_security_diff_sessions(
    prev_hashes: *const u64,
    prev_len: usize,
    curr_hashes: *const u64,
    curr_len: usize,
    out_summary: *mut VesperSessionDiffSummary,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(out) = out_summary.as_mut() else {
            return -1;
        };
        let prev = if prev_hashes.is_null() || prev_len == 0 {
            &[]
        } else {
            slice::from_raw_parts(prev_hashes, prev_len)
        };
        let curr = if curr_hashes.is_null() || curr_len == 0 {
            &[]
        } else {
            slice::from_raw_parts(curr_hashes, curr_len)
        };
        let s = diff_sessions(prev, curr);
        *out = VesperSessionDiffSummary {
            added_count: s.added_count,
            removed_count: s.removed_count,
            suspicious_new_count: s.suspicious_new_count,
        };
        0
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_perf_set_mode(rt: *mut VesperRuntime, mode: u32) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(rt), Some(m)) = (rt.as_ref(), PerfMode::from_u32(mode)) else {
            return -1;
        };
        rt.diag.active_perf_mode.store(m as u32, Ordering::Release);
        0
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_perf_get_mode(rt: *const VesperRuntime) -> u32 {
    catch_unwind(AssertUnwindSafe(|| {
        rt.as_ref()
            .map(|r| r.diag.active_perf_mode.load(Ordering::Acquire))
            .unwrap_or(PerfMode::Balanced as u32)
    }))
    .unwrap_or(PerfMode::Balanced as u32)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_perf_get_profile(
    mode: u32,
    thermal_state: u8,
    low_power_mode: u8,
    out_profile: *mut VesperPerfProfile,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(m), Some(out)) = (PerfMode::from_u32(mode), out_profile.as_mut()) else {
            return -1;
        };
        let p = resolve_perf_profile(m, thermal_state, low_power_mode != 0);
        *out = VesperPerfProfile {
            mode: p.mode as u32,
            max_concurrent_downloads: p.max_concurrent_downloads,
            max_prefetch_items: p.max_prefetch_items,
            cache_budget_mb: p.cache_budget_mb,
            max_fps: p.max_fps,
            enable_animations: u8::from(p.enable_animations),
            enable_blur_effects: u8::from(p.enable_blur_effects),
            enable_autoplay_video: u8::from(p.enable_autoplay_video),
            enable_background_indexing: u8::from(p.enable_background_indexing),
            sqlite_batch_size: p.sqlite_batch_size,
        };
        0
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_cache_put(
    rt: *const VesperRuntime,
    key: *const c_char,
    data: *const u8,
    data_len: usize,
    ttl_secs: u64,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(rt), Some(k)) = (rt.as_ref(), opt_cstr(key)) else {
            return -1;
        };
        let bytes = if data.is_null() || data_len == 0 {
            &[]
        } else {
            slice::from_raw_parts(data, data_len)
        };
        let Ok(mut cache) = rt.cache.lock() else {
            return -2;
        };
        if cache.put(k, bytes, ttl_secs) { 0 } else { -1 }
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_cache_get(
    rt: *const VesperRuntime,
    key: *const c_char,
    out_buf: *mut u8,
    out_cap: usize,
    out_len: *mut usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(rt), Some(k)) = (rt.as_ref(), opt_cstr(key)) else {
            return -1;
        };
        let Ok(mut cache) = rt.cache.lock() else {
            return -2;
        };
        let Some(data) = cache.get(k) else {
            return 1; // miss
        };
        if !out_len.is_null() {
            *out_len = data.len();
        }
        if out_buf.is_null() || out_cap < data.len() {
            return -3; // buffer too small
        }
        ptr::copy_nonoverlapping(data.as_ptr(), out_buf, data.len());
        0
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_cache_trim_to_ratio(
    rt: *const VesperRuntime,
    keep_percent: u32,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(rt) = rt.as_ref() else { return -1 };
        let Ok(mut cache) = rt.cache.lock() else {
            return -2;
        };
        let _ = cache.trim_to_ratio(keep_percent);
        0
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_cache_clear(rt: *const VesperRuntime) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(rt) = rt.as_ref() else { return -1 };
        let Ok(mut cache) = rt.cache.lock() else {
            return -2;
        };
        cache.clear();
        0
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_cache_get_stats(
    rt: *const VesperRuntime,
    out_stats: *mut VesperCacheStats,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(rt), Some(out)) = (rt.as_ref(), out_stats.as_mut()) else {
            return -1;
        };
        let Ok(cache) = rt.cache.lock() else {
            return -2;
        };
        let s = cache.stats();
        *out = VesperCacheStats {
            entry_count: s.entry_count,
            current_bytes: s.current_bytes,
            max_bytes: s.max_bytes,
            hit_count: s.hit_count,
            miss_count: s.miss_count,
            eviction_count: s.eviction_count,
        };
        0
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_search_index_message(
    rt: *const VesperRuntime,
    message_id: u64,
    chat_id: i64,
    timestamp_unix: i64,
    text: *const c_char,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(rt), Some(t)) = (rt.as_ref(), opt_cstr(text)) else {
            return -1;
        };
        let Ok(mut idx) = rt.search.lock() else {
            return -2;
        };
        if idx.index_message(message_id, chat_id, timestamp_unix, t) { 0 } else { -1 }
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_search_remove_message(
    rt: *const VesperRuntime,
    message_id: u64,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(rt) = rt.as_ref() else { return -1 };
        let Ok(mut idx) = rt.search.lock() else {
            return -2;
        };
        if idx.remove_message(message_id) { 0 } else { 1 }
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_search_query(
    rt: *const VesperRuntime,
    query: *const c_char,
    chat_filter_or_zero: i64,
    out_hits: *mut VesperSearchHit,
    max_hits: usize,
) -> usize {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(rt), Some(q)) = (rt.as_ref(), opt_cstr(query)) else {
            return 0;
        };
        if out_hits.is_null() || max_hits == 0 {
            return 0;
        }
        let Ok(idx) = rt.search.lock() else {
            return 0;
        };
        rt.diag.inc_search();
        let filter = if chat_filter_or_zero == 0 {
            None
        } else {
            Some(chat_filter_or_zero)
        };
        let hits = idx.query(q, filter, max_hits);
        for (i, h) in hits.iter().enumerate() {
            *out_hits.add(i) = VesperSearchHit {
                message_id: h.message_id,
                chat_id: h.chat_id,
                timestamp_unix: h.timestamp_unix,
                score: h.score,
            };
        }
        hits.len()
    }))
    .unwrap_or(0)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_storage_hash_bytes(data: *const u8, data_len: usize) -> u64 {
    catch_unwind(AssertUnwindSafe(|| {
        if data.is_null() || data_len == 0 {
            return content_hash(&[]);
        }
        content_hash(slice::from_raw_parts(data, data_len))
    }))
    .unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn vesper_storage_quota_exceeded(current_bytes: u64, max_bytes: u64) -> i32 {
    i32::from(quota_exceeded(current_bytes, max_bytes))
}

#[no_mangle]
pub unsafe extern "C" fn vesper_downloads_enqueue(
    rt: *const VesperRuntime,
    item_id: u64,
    filename: *const c_char,
    expected_bytes: u64,
    priority: u8,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(rt) = rt.as_ref() else { return -1 };
        let fname = opt_cstr(filename).unwrap_or("download.bin");
        let Ok(mut q) = rt.downloads.lock() else {
            return -2;
        };
        if q.enqueue(item_id, fname, expected_bytes, priority) {
            rt.diag.inc_download();
            0
        } else {
            -1
        }
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_downloads_cancel(rt: *const VesperRuntime, item_id: u64) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(rt) = rt.as_ref() else { return -1 };
        let Ok(mut q) = rt.downloads.lock() else {
            return -2;
        };
        if q.cancel(item_id) { 0 } else { 1 }
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_downloads_pending_count(rt: *const VesperRuntime) -> usize {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(rt) = rt.as_ref() else { return 0 };
        rt.downloads.lock().map(|q| q.pending_count()).unwrap_or(0)
    }))
    .unwrap_or(0)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_network_eval_flood_wait(
    flood_wait_secs: u32,
    attempt: u32,
    max_attempts: u32,
    out_decision: *mut VesperBackoffDecision,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(out) = out_decision.as_mut() else {
            return -1;
        };
        let d = eval_flood_wait(flood_wait_secs, attempt, max_attempts);
        *out = VesperBackoffDecision {
            should_retry: u8::from(d.should_retry),
            wait_ms: d.wait_ms,
            attempt: d.attempt,
        };
        0
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_export_messages_json(
    rt: *mut VesperRuntime,
    chat_title: *const c_char,
    ids: *const u64,
    timestamps: *const i64,
    senders: *const *const c_char,
    bodies: *const *const c_char,
    count: usize,
    format: u32,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(fmt) = ExportFormat::from_u32(format) else {
            return ptr::null_mut();
        };
        let title = opt_cstr(chat_title).unwrap_or("Vesper Chat");
        let mut msgs = Vec::with_capacity(count.min(10_000));
        if count > 0 && !ids.is_null() && !timestamps.is_null() && !senders.is_null() && !bodies.is_null() {
            for i in 0..count.min(10_000) {
                let sender = opt_cstr(*senders.add(i)).unwrap_or("");
                let body = opt_cstr(*bodies.add(i)).unwrap_or("");
                msgs.push(ExportMessage {
                    id: *ids.add(i),
                    timestamp_unix: *timestamps.add(i),
                    sender,
                    body,
                });
            }
        }
        if let Some(rt) = rt.as_ref() {
            rt.diag.inc_export();
        }
        let rendered = export_messages(title, &msgs, fmt);
        to_owned_c(&rendered)
    }))
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn vesper_diagnostics_get_snapshot(
    rt: *const VesperRuntime,
    out_snapshot: *mut VesperDiagnosticsSnapshot,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let (Some(rt), Some(out)) = (rt.as_ref(), out_snapshot.as_mut()) else {
            return -1;
        };
        let (cache_bytes, cache_entries) = rt
            .cache
            .lock()
            .map(|c| {
                let s = c.stats();
                (s.current_bytes, s.entry_count)
            })
            .unwrap_or((0, 0));
        *out = VesperDiagnosticsSnapshot {
            abi_version: VESPER_ABI_VERSION,
            total_link_checks: rt.diag.total_link_checks.load(Ordering::Relaxed),
            total_links_denied: rt.diag.total_links_denied.load(Ordering::Relaxed),
            total_links_confirmed: rt.diag.total_links_confirmed.load(Ordering::Relaxed),
            total_redactions: rt.diag.total_redactions.load(Ordering::Relaxed),
            total_downloads_queued: rt.diag.total_downloads_queued.load(Ordering::Relaxed),
            total_search_queries: rt.diag.total_search_queries.load(Ordering::Relaxed),
            total_exports: rt.diag.total_exports.load(Ordering::Relaxed),
            cache_bytes,
            cache_entries,
            risk_indicator_count: PRELIMINARY_RISK_DOMAINS.len() as u32,
            active_perf_mode: rt.diag.active_perf_mode.load(Ordering::Acquire),
        };
        0
    }))
    .unwrap_or(-1)
}

// ---------------------------------------------------------------------------
// Stage 3 & Stage 4 C ABI Extensions (100% backwards-compatible with ABI v1)
// ---------------------------------------------------------------------------

#[no_mangle]
pub extern "C" fn vesper_abi_version() -> u32 {
    VESPER_ABI_VERSION
}

#[no_mangle]
pub unsafe extern "C" fn vesper_string_free(s: *mut c_char) {
    vesper_ffi_string_free(s);
}

#[no_mangle]
pub extern "C" fn vesper_core_info_json() -> *mut c_char {
    catch_unwind(|| {
        let json = format!(
            "{{\"abi_version\":{},\"version\":\"{}\",\"crates\":14,\"risk_domains\":{},\"no_webkit\":true,\"custom_crypto\":false,\"modules\":[\"vesper-core\",\"vesper-security\",\"vesper-cache\",\"vesper-search\",\"vesper-storage\",\"vesper-downloads\",\"vesper-media\",\"vesper-filters\",\"vesper-export\",\"vesper-indexer\",\"vesper-network\",\"vesper-diagnostics\",\"vesper-ffi\",\"vesper-benchmarks\"]}}",
            VESPER_ABI_VERSION,
            vesper_core::VESPER_VERSION_STRING,
            PRELIMINARY_RISK_DOMAINS.len()
        );
        to_owned_c(&json)
    })
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn vesper_media_inspect_json(
    data: *const u8,
    data_len: usize,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: caller guarantees `data` is readable for `data_len` bytes when non-NULL.
        let bytes = if data.is_null() || data_len == 0 {
            &[]
        } else {
            slice::from_raw_parts(data, data_len)
        };
        let meta = vesper_media::inspect_media(bytes);
        let json = format!(
            "{{\"kind\":\"{}\",\"brand\":\"{}\",\"width\":{},\"height\":{},\"exif_orientation\":{},\"duration_ms\":{},\"animated\":{},\"has_opus_header\":{}}}",
            meta.kind.as_str(),
            meta.brand,
            meta.width,
            meta.height,
            meta.exif_orientation,
            meta.duration_ms,
            meta.animated,
            meta.has_opus_header
        );
        to_owned_c(&json)
    }))
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn vesper_media_dhash64(
    rgba: *const u8,
    width: u32,
    height: u32,
) -> u64 {
    catch_unwind(AssertUnwindSafe(|| {
        if rgba.is_null() || width == 0 || height == 0 {
            return 0;
        }
        let Some(len) = (width as usize)
            .checked_mul(height as usize)
            .and_then(|px| px.checked_mul(4))
        else {
            return 0;
        };
        // SAFETY: caller guarantees `rgba` is readable for `width * height * 4` bytes.
        let bytes = slice::from_raw_parts(rgba, len);
        vesper_media::dhash64_rgba(bytes, width, height).unwrap_or(0)
    }))
    .unwrap_or(0)
}

#[no_mangle]
pub unsafe extern "C" fn vesper_thumbnail_rgba(
    src_rgba: *const u8,
    src_w: u32,
    src_h: u32,
    dst_w: u32,
    dst_h: u32,
    out_rgba: *mut u8,
    out_len: usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if src_rgba.is_null() || out_rgba.is_null() || src_w == 0 || src_h == 0 || dst_w == 0 || dst_h == 0 {
            return -1;
        }
        let Some(src_len) = (src_w as usize)
            .checked_mul(src_h as usize)
            .and_then(|px| px.checked_mul(4))
        else {
            return -2;
        };
        let Some(expected_out) = (dst_w as usize)
            .checked_mul(dst_h as usize)
            .and_then(|px| px.checked_mul(4))
        else {
            return -2;
        };
        if out_len < expected_out {
            return -3;
        }
        // SAFETY: bounds checked above; caller provides non-overlapping readable src & writable dst.
        let src = slice::from_raw_parts(src_rgba, src_len);
        let Some(thumb) = vesper_media::generate_thumbnail_rgba(src, src_w, src_h, dst_w, dst_h) else {
            return -4;
        };
        ptr::copy_nonoverlapping(thumb.as_ptr(), out_rgba, expected_out);
        0
    }))
    .unwrap_or(-99)
}

#[no_mangle]
pub extern "C" fn vesper_perf_budget_json(mode: u32, thermal_state: u8) -> *mut c_char {
    catch_unwind(|| {
        let req_mode = PerfMode::from_u32(mode).unwrap_or(PerfMode::Balanced);
        let prof = resolve_perf_profile(req_mode, thermal_state, false);
        let media = vesper_media::policy_for_mode(prof.mode);
        let json = format!(
            "{{\"requested_mode\":\"{}\",\"effective_mode\":\"{}\",\"thermal_state\":{},\"max_concurrent_downloads\":{},\"max_prefetch_items\":{},\"cache_budget_mb\":{},\"max_fps\":{},\"sqlite_batch_size\":{},\"max_thumbnail_px\":{},\"max_video_height\":{},\"max_audio_bitrate_kbps\":{},\"enable_animations\":{},\"enable_blur_effects\":{},\"enable_autoplay_video\":{},\"enable_background_indexing\":{}}}",
            req_mode.as_str(),
            prof.mode.as_str(),
            thermal_state,
            prof.max_concurrent_downloads,
            prof.max_prefetch_items,
            prof.cache_budget_mb,
            prof.max_fps,
            prof.sqlite_batch_size,
            media.max_thumbnail_px,
            media.max_video_height,
            media.max_audio_bitrate_kbps,
            prof.enable_animations,
            prof.enable_blur_effects,
            prof.enable_autoplay_video,
            prof.enable_background_indexing
        );
        to_owned_c(&json)
    })
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub extern "C" fn vesper_trigram_bench_json() -> *mut c_char {
    catch_unwind(|| {
        use std::time::Instant;

        // 1. URL policy microbench (2,000 ops)
        let pol = SecurityPolicy::new();
        let urls = [
            "https://example.org/docs",
            "https://sub.iosusclient.icu/x",
            "https://xn--pple-43d.com/",
            "https://user:pass@bank.example/",
        ];
        let url_ops = 2_000usize;
        let t0 = Instant::now();
        let mut denied = 0usize;
        for i in 0..url_ops {
            if pol.evaluate_link(urls[i & 3], true, true, true, 0).decision == Decision::Deny {
                denied += 1;
            }
        }
        let url_us = t0.elapsed().as_secs_f64() * 1e6;

        // 2. Trigram substring search microbench (500 docs indexed + 100 queries)
        let mut tg = vesper_search::TrigramIndex::new(1_024);
        let doc_count = 500usize;
        let t1 = Instant::now();
        for i in 0..doc_count {
            tg.upsert(vesper_search::IndexedRecord {
                message_id: i as u64,
                chat_id: (i % 10) as i64,
                sender_id: (i % 7) as i64,
                timestamp_unix: 1_700_000_000 + i as i64,
                media_type: if i % 3 == 0 {
                    vesper_search::MessageMediaType::Photo
                } else {
                    vesper_search::MessageMediaType::None
                },
                text: "Привет мир Vesper быстрый триграммный поиск без WebKit".to_string(),
            });
        }
        let tg_index_us = t1.elapsed().as_secs_f64() * 1e6;

        let tg_queries = 100usize;
        let t2 = Instant::now();
        let mut tg_hits = 0usize;
        for i in 0..tg_queries {
            let q = vesper_search::TrigramQuery {
                substring: "триграмм".to_string(),
                chat_id: Some((i % 10) as i64),
                sender_id: None,
                date_from: None,
                date_to: None,
                media_type: None,
                max_hits: 20,
            };
            tg_hits += tg.query(&q).len();
        }
        let tg_query_us = t2.elapsed().as_secs_f64() * 1e6;

        // 3. SHA-256 content-addressed dedup microbench (64 x 4 KiB)
        let chunk = vec![0x5Au8; 4096];
        let sha_ops = 64usize;
        let t3 = Instant::now();
        let mut last_hash = 0u8;
        for _ in 0..sha_ops {
            last_hash ^= vesper_core::sha256(&chunk)[0];
        }
        let sha_us = t3.elapsed().as_secs_f64() * 1e6;

        // 4. RGBA thumbnail downscale + dhash64 (128x128 -> 32x32)
        let src_w = 128u32;
        let src_h = 128u32;
        let mut img = vec![0u8; (src_w * src_h * 4) as usize];
        for i in 0..(src_w * src_h) as usize {
            img[i * 4] = (i & 0xFF) as u8;
            img[i * 4 + 1] = ((i >> 2) & 0xFF) as u8;
            img[i * 4 + 2] = ((i >> 4) & 0xFF) as u8;
            img[i * 4 + 3] = 255;
        }
        let t4 = Instant::now();
        let _thumb = vesper_media::generate_thumbnail_rgba(&img, src_w, src_h, 32, 32);
        let dhash = vesper_media::dhash64_rgba(&img, src_w, src_h).unwrap_or(0);
        let thumb_us = t4.elapsed().as_secs_f64() * 1e6;

        let json = format!(
            "{{\"url_policy_ops\":{},\"url_policy_total_us\":{:.1},\"url_policy_us_per_op\":{:.3},\"url_denied\":{},\"trigram_docs\":{},\"trigram_index_us\":{:.1},\"trigram_queries\":{},\"trigram_query_total_us\":{:.1},\"trigram_query_us_per_op\":{:.2},\"trigram_hits\":{},\"sha256_ops_4kib\":{},\"sha256_total_us\":{:.1},\"sha256_us_per_op\":{:.2},\"sha256_check\":{},\"thumb_128_to_32_plus_dhash_us\":{:.1},\"dhash64\":\"{:016x}\"}}",
            url_ops,
            url_us,
            url_us / url_ops as f64,
            denied,
            doc_count,
            tg_index_us,
            tg_queries,
            tg_query_us,
            tg_query_us / tg_queries as f64,
            tg_hits,
            sha_ops,
            sha_us,
            sha_us / sha_ops as f64,
            last_hash,
            thumb_us,
            dhash
        );
        to_owned_c(&json)
    })
    .unwrap_or(ptr::null_mut())
}
