# Vesper — RustCore Migration & Differential Verification Plan (`RUST_MIGRATION.md`)

**Goal:** Gradually offload CPU-, memory-, and security-critical non-MTProto subsystems from Swift into a single umbrella Rust `staticlib` (`libvesper_ffi.a`) without breaking Telegram MTProto compatibility or introducing instability.

**Strict Invariant:** Telegram MTProto cryptography, key exchange, and socket framing remain **100% inside upstream `MTProtoKit`**. `RustCore` implements **zero custom cryptography**.

---

## 5-Stage Migration Roadmap

| Stage | Scope | RustCore Crates | Rollback Trigger |
|---|---|---|---|
| **Stage 1 (Done — Host & iOS lib)** | Core types, link security policy (17 preliminary indicators), secret redactor, session diff, perf profile resolver, LRU cache, inverted search, storage dedup, download queue, FLOOD_WAIT backoff, export formatters, diagnostics. | All 14 crates in `RustCore/`, unified via `libvesper_ffi.a` (`ABI v1`). | `vesper_ffi_self_test() != 0` or ABI mismatch. |
| **Stage 2 (Shadow Integration)** | Wire `VesperSwiftBridge` into `Telegram-iOS` alongside existing Swift code in read-only shadow mode (compare decisions/metrics without overriding Swift). | `vesper-security`, `vesper-diagnostics`, `vesper-core`. | Divergence > 0% on golden URL corpus or p99 latency > 2 ms on A13. |
| **Stage 3 (Active Security & Perf Gate)** | Make `vesper-security` authoritative for link routing (`VESPER_NO_WEBKIT=1` / `FirefoxD` handoff) and `vesper-core` authoritative for thermal/battery tuning policies. | `vesper-security`, `vesper-core`, `vesper-network`. | False-negative on any of 17 risk domains or crash/hang > 0. |
| **Stage 4 (Cache, Search & Downloads)** | Shift bounded LRU cache, local UTF-8 message search, batch indexer, and download queue priority/sanitization to `RustCore`. | `vesper-cache`, `vesper-search`, `vesper-indexer`, `vesper-downloads`, `vesper-storage`. | Peak RSS increase > 10% on 4 GB A13 or lost search hit vs Postbox. |
| **Stage 5 (Export & Advanced Filters)** | Enable `vesper-export` (HTML/JSON/TXT/PDFKit handoff) and `vesper-filters` keyword/channel rules in `Настройки → Vesper`. | `vesper-export`, `vesper-filters`, `vesper-media`. | Export corruption or UI frame drop > 2% at 60 Hz. |

---

## 11-Step Differential / Shadow Verification & Rollback Procedure

1. **ABI Version Pin:** Verify `vesper_ffi_abi_version() == VESPER_FFI_ABI_VERSION` at app launch before calling any stateful API.
2. **Startup Self-Test:** Run `vesper_ffi_self_test()`; on non-zero return, disable RustCore fast paths and fall back cleanly to Swift/upstream behavior with a logged warning.
3. **Single Umbrella `staticlib` Check:** Verify the final iOS binary links exactly **one** Rust `staticlib` (`libvesper_ffi.a`) to prevent duplicate `__rustc::rust_begin_unwind` symbols.
4. **Zero-Panic Audit:** Confirm every `extern "C"` entrypoint wraps logic in `catch_unwind` and checks every pointer/length before dereferencing.
5. **Shadow Corpus Replay:** Replay synthetic URL/message/query fixtures against both Swift baseline and `RustCore`; log counts of mismatches (never raw URLs/tokens).
6. **Latency & RSS Budget Gate:** Measure p50/p95/p99 latency and peak RSS on target iPhone 11 Pro (A13, 4 GB RAM) across all 5 `PerfMode` profiles.
7. **Deterministic Backpressure Test:** Flood `BoundedQueue` and `DownloadQueue` past capacity; verify explicit rejection without unbounded heap growth.
8. **Thermal & Low-Power Transition Test:** Simulate `NSProcessInfoThermalState` `0..=3` and Low Power Mode; verify automatic step-down to `THERMAL_PROTECTION` / `BATTERY_SAVER`.
9. **Secret-Redaction Canary Test:** Inject fake canary tokens (`api_hash=CANARY...`, `?token=CANARY...`, JWT shapes) into `vesper_security_redact_secrets`; assert zero canary leaks.
10. **Feature-Flag Kill Switch:** Keep a local toggle under `Настройки → Vesper → Rust Core` to disable optional RustCore paths instantaneously without reinstalling.
11. **Clean Rollback:** Revert to the previous tagged `libvesper_ffi.a` artifact (verified via `Artifacts/SHA256SUMS.txt`) or drop `0003-vesper-settings-and-rustcore-bazel.patch` to restore pure-Swift upstream behavior.
