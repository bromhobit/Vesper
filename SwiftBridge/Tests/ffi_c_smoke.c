#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "vesper_ffi.h"

int main(void) {
    assert(vesper_ffi_abi_version() == VESPER_FFI_ABI_VERSION);
    assert(vesper_ffi_self_test() == 0);
    assert(vesper_security_risk_domain_count() == 17);
    assert(vesper_security_is_risk_domain("sub.iosusclient.icu") == 1);
    assert(vesper_security_is_risk_domain("example.org") == 0);
    assert(strcmp(vesper_ffi_decision_name(VESPER_DECISION_COPY_ONLY), "COPY_ONLY") == 0);
    assert(strcmp(vesper_ffi_perf_mode_name(VESPER_PERF_THERMAL_PROTECTION), "THERMAL_PROTECTION") == 0);

    vesper_runtime_t *rt = vesper_runtime_create(1024 * 1024);
    assert(rt != NULL);

    /* Link policy checks */
    vesper_link_request_t req = {
        .url = "https://881dfh.shop/promo",
        .user_gesture = 1,
        .no_webkit_mode = 1,
        .firefox_d_available = 1,
        .redirect_depth = 0
    };
    vesper_link_result_t res;
    assert(vesper_security_evaluate_link(rt, &req, &res) == 0);
    assert(res.decision == VESPER_DECISION_DENY);
    assert((res.flags & VESPER_SEC_FLAG_RISK_INDICATOR) != 0);

    req.url = "https://example.org/docs";
    req.firefox_d_available = 0;
    assert(vesper_security_evaluate_link(rt, &req, &res) == 0);
    assert(res.decision == VESPER_DECISION_COPY_ONLY);

    /* Secret redactor */
    char *red = vesper_security_redact_secrets(rt, "ok api_hash=deadbeef https://a.example/?k=secret");
    assert(red != NULL);
    assert(strstr(red, "deadbeef") == NULL);
    assert(strstr(red, "secret") == NULL);
    vesper_ffi_string_free(red);

    /* Session diff */
    uint64_t prev[2] = {10, 20};
    uint64_t curr[3] = {20, 30, 40};
    vesper_session_diff_summary_t diff;
    assert(vesper_security_diff_sessions(prev, 2, curr, 3, &diff) == 0);
    assert(diff.added_count == 2 && diff.removed_count == 1 && diff.suspicious_new_count == 2);

    /* Perf profile */
    assert(vesper_perf_set_mode(rt, VESPER_PERF_PERFORMANCE) == 0);
    assert(vesper_perf_get_mode(rt) == VESPER_PERF_PERFORMANCE);
    vesper_perf_profile_t prof;
    assert(vesper_perf_get_profile(VESPER_PERF_PERFORMANCE, 2, 0, &prof) == 0);
    assert(prof.mode == VESPER_PERF_THERMAL_PROTECTION);

    /* Cache */
    const uint8_t payload[] = "vesper-cache-data";
    assert(vesper_cache_put(rt, "k1", payload, sizeof(payload), 60) == 0);
    uint8_t out[64];
    size_t out_len = 0;
    assert(vesper_cache_get(rt, "k1", out, sizeof(out), &out_len) == 0);
    assert(out_len == sizeof(payload) && memcmp(out, payload, sizeof(payload)) == 0);

    /* Search */
    assert(vesper_search_index_message(rt, 101, 5, 1700000000, "Привет Vesper search") == 0);
    vesper_search_hit_t hits[4];
    assert(vesper_search_query(rt, "vesper", 5, hits, 4) == 1);
    assert(hits[0].message_id == 101);

    /* Storage + Downloads + Network backoff */
    assert(vesper_storage_quota_exceeded(200, 100) == 1);
    assert(vesper_downloads_enqueue(rt, 7, "../../evil.sh", 123, 5) == 0);
    assert(vesper_downloads_pending_count(rt) == 1);
    vesper_backoff_decision_t bw;
    assert(vesper_network_eval_flood_wait(15, 0, 3, &bw) == 0);
    assert(bw.should_retry == 1 && bw.wait_ms == 15000);

    /* Export */
    uint64_t ids[1] = {1};
    int64_t ts[1] = {1700000000};
    const char *senders[1] = {"Alice"};
    const char *bodies[1] = {"Hello Vesper"};
    char *pdf = vesper_export_messages_json(rt, "Chat", ids, ts, senders, bodies, 1, VESPER_EXPORT_PDF);
    assert(pdf != NULL && strncmp(pdf, "%PDF-1.4", 8) == 0);
    vesper_ffi_string_free(pdf);

    /* Diagnostics */
    vesper_diagnostics_snapshot_t snap;
    assert(vesper_diagnostics_get_snapshot(rt, &snap) == 0);
    assert(snap.abi_version == 1);
    assert(snap.risk_indicator_count == 17);
    assert(snap.total_link_checks >= 2);
    assert(snap.total_downloads_queued == 1);
    assert(snap.total_search_queries == 1);
    assert(snap.total_exports == 1);

    /* Stage 3 & 4 ABI checks */
    assert(vesper_abi_version() == VESPER_FFI_ABI_VERSION);
    char *info = vesper_core_info_json();
    assert(info != NULL && strstr(info, "\"crates\":14") != NULL);
    vesper_string_free(info);

    const uint8_t png_hdr[24] = {
        0x89,'P','N','G',0x0D,0x0A,0x1A,0x0A,
        0,0,0,13,'I','H','D','R',
        0,0,0,64, 0,0,0,32
    };
    char *mjson = vesper_media_inspect_json(png_hdr, sizeof(png_hdr));
    assert(mjson != NULL && strstr(mjson, "\"kind\":\"png\"") != NULL && strstr(mjson, "\"width\":64") != NULL);
    vesper_string_free(mjson);

    uint8_t src_rgba[8 * 8 * 4];
    for (size_t i = 0; i < sizeof(src_rgba); i++) src_rgba[i] = (uint8_t)(i & 0xFFu);
    uint8_t dst_rgba[4 * 4 * 4];
    assert(vesper_thumbnail_rgba(src_rgba, 8, 8, 4, 4, dst_rgba, sizeof(dst_rgba)) == 0);
    (void)vesper_media_dhash64(src_rgba, 8, 8);

    char *pjson = vesper_perf_budget_json(VESPER_PERF_PERFORMANCE, 2);
    assert(pjson != NULL && strstr(pjson, "\"effective_mode\":\"THERMAL_PROTECTION\"") != NULL);
    vesper_string_free(pjson);

    char *bjson = vesper_trigram_bench_json();
    assert(bjson != NULL && strstr(bjson, "\"url_policy_ops\":2000") != NULL && strstr(bjson, "\"trigram_docs\":500") != NULL);
    vesper_string_free(bjson);

    vesper_runtime_destroy(rt);
    printf("vesper ffi_c_smoke: OK\n");
    return 0;
}
