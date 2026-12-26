# VESPER — Performance Benchmarks & A13 Target Matrix

**Honesty Notice:** All numeric measurements in Section 1 were executed on a **Linux `x86_64` development host**, **NOT** on an iPhone 11 Pro / A13 Bionic. Target goals in Section 2 are engineering budgets for `iPhone12,3` (4 GB RAM, OLED 60 Hz), **NOT** measured results. Physical on-device testing requires a macOS/Xcode/Bazel build of `Vesper.ipa` and is currently **`NOT TESTED`**.

---

## 1. Measured Host Benchmarks (Linux `x86_64` — REAL DATA)

- **Host CPU:** `Intel(R) Core(TM) Ultra 7 258V` (8 cores)
- **Host RAM:** `30 GiB` (CachyOS Linux `x86_64`)
- **Compiler:** `rustc 1.102.0-nightly` (`--release --offline`, zero external crates)
- **Source:** `RustCore/vesper-benchmarks` (Stage 2, board `#192`, `cargo test --workspace --offline`: **22/22 PASS**; `libvesper_ffi.a` iOS `-Z build-std=std,panic_abort`: `800K`, `0` `rust_eh_personality` undefs, `36` exported `_vesper_*` symbols)

| Benchmark | Workload | Stage 1 (`#178`) | Stage 2 (`#192`) | Per-Op / Throughput (Stage 2) | Notes |
|-----------|----------|------------------|------------------|-------------------------------|-------|
| `security_eval_link` | `100,000` link evaluations | `10.37 ms` | **`11.87 ms`** | **`0.119 µs/op`** | `denied=60,000` (17 risk indicators, IDN, userinfo, scheme, bidi) |
| `security_redact_secrets` | `50,000` redaction passes | `6.30 ms` | **`7.64 ms`** | **`0.153 µs/op`** | `redactions=150,000` |
| `cache_put_get_256b` | `50,000` put/get pairs (256 B) | `22.12 ms` | **`31.57 ms`** | **`0.631 µs/pair`** | `evictions=0` (Stage 2 adds peak/eviction tracking) |
| `search_index` | `10,000` documents | `19.76 ms` | **`21.26 ms`** | **`2.126 µs/doc`** | UTF-8 Cyrillic/Latin inverted index + sender/date metadata |
| `search_query` | `1,000` queries | `435.93 ms` | **`432.58 ms`** | **`432.583 µs/query`** | `hits=20,000` (candidate for optimization before large chat histories) |
| `storage_hash_100mib` | `100 MiB` contiguous buffer | `97.39 ms` | **`95.91 ms`** | **`1.02 GiB/s`** | FNV-1a dedup hash (non-cryptographic; SHA-256 added in `vesper-core`) |
| `export_json_1k_msgs` | `1,000` messages -> JSON | `0.21 ms` | **`0.22 ms`** | **`96,924 bytes`** | Bounded export formatter w/ `\u003c`/`\u003e` JSON escaping |

### Companion C11 Policy Core Verification (`Extensions/Performance/Core/`)

- **Host test (`clang -std=c11 -O2 -Wall -Wextra -Werror -fsanitize=address,undefined`):** **`6/6 PASS`** (`vesper_perf_policy host tests: ALL PASSED`).
- **iOS cross-compile (`arm64-apple-ios15.0`, `-O2 -Wall -Wextra -Werror`):** **PASS**, object size **`2,805 bytes`** (`__TEXT=2501`, `__DATA=80`, `others=224`), `0` warnings, `0` dynamic allocations, `0` WebKit, `0` `@available`.
- **Swift static audit (`Extensions/Performance/*.swift`):** **7/7 files** delimiter-balanced, `0` `WebKit`, `0` `SFSafariViewController`, `0` `@available`. Swift compilation itself is **`NOT TESTED`** on Linux (requires macOS/Xcode `swiftc`).

> **Engineering Observation (`search_query`):** On Linux `x86_64`, `search_query` averaged `435.934 µs/query` across `1,000` queries returning `20,000` hits (`~20 hits/query`). Before scaling `vesper-search` to 100k+ message archives on A13 efficiency cores, benchmark posting-list intersection early termination and pre-tokenized query caching on physical hardware.

---

## 2. A13 Bionic Target Goals (`iPhone12,3`, 4 GB RAM, OLED 60 Hz) — TARGETS ONLY

These budgets guide `Extensions/Performance/Core/vesper_perf_policy.c` and Swift tuning layers. They are **NOT** measured numbers.

| Metric | Target Budget (`BALANCED`) | Target Budget (`BATTERY_SAVER` / `ULTRA_LIGHT`) | On-Device Status |
|--------|----------------------------|-------------------------------------------------|------------------|
| Cold launch to first interactive frame | `<= 650 ms` | `<= 800 ms` (lazy post-frame warm deferred) | **NOT TESTED** |
| Scroll frame pacing (chat list / feed) | `60 FPS` (`<= 16.6 ms/frame`, < 1% dropped) | `30 FPS` cap (`<= 33.3 ms/frame`) | **NOT TESTED** |
| Idle resident memory (RSS, no active video) | `<= 180 MB` | `<= 120 MB` | **NOT TESTED** |
| Peak RSS during media/chat scrolling | `<= 420 MB` (well below iOS Jetsam ~1.4–2.0 GB) | `<= 260 MB` | **NOT TESTED** |
| In-memory decoded cache budget | `128 MB` (`192 MB` `PERFORMANCE`) | `80 MB` / `48 MB` (`24 MB` critical pressure) | **NOT TESTED** |
| Thumbnail cache budget | `64 MB` | `40 MB` / `24 MB` | **NOT TESTED** |
| Security link check (`vesper_security_evaluate_link`) | `<= 5 µs/eval` on A13 P-core | `<= 15 µs/eval` on A13 E-core | **NOT TESTED** |
| `search_query` (10k-doc local index) | `<= 3 ms/query` P95 | `<= 8 ms/query` P95 | **NOT TESTED** |
| Thermal escalation latency (`serious`/`critical`) | Immediate mode drop (`<= 1` event tick) | Immediate (`max_fps=24` / `15`) | **NOT TESTED** |
| SQLite write batching (`synchronous=NORMAL`, WAL) | `128 rows / 120 ms` (`mmap=32 MB`) | `64 rows / 250 ms` / `32 rows / 500 ms` (`mmap=0`) | **NOT TESTED** |

---

## 3. Physical iPhone 11 Pro On-Device Verification Matrix

| Scenario | Status | Notes |
|----------|--------|-------|
| `PERFORMANCE` mode (`60 Hz`, 4 DL / 4 decode) | **NOT TESTED** | Requires macOS/Xcode/Bazel `Vesper.ipa` |
| `BALANCED` mode (`60 Hz`, 3 DL / 3 decode) | **NOT TESTED** | Default mode |
| `BATTERY_SAVER` mode (`30 Hz`, no blur/autoplay) | **NOT TESTED** | Also enforced automatically under Low Power Mode |
| `ULTRA_LIGHT` mode (`30 Hz`, 0% anim, `mmap=0`) | **NOT TESTED** | Minimum memory footprint profile |
| `THERMAL_PROTECTION` (`serious` / `critical`) | **NOT TESTED** | Requires sustained heat soak + `os_signpost` |
| Memory pressure warning / critical eviction | **NOT TESTED** | Requires `simulateMemoryWarning` / Jetsam capture |
| Background transition throttling (`15 FPS` / `.background` QoS) | **NOT TESTED** | Verify via Xcode Energy Gauge |
| VideoToolbox H.264/HEVC HW decode & AVFoundation audio IO | **NOT TESTED** | Requires Instruments -> Video / Energy |
| Battery drain over 30-min chat scroll | **NOT TESTED** | Compare `BALANCED` vs `BATTERY_SAVER` vs stock |

---

## 4. Reproducing Host Benchmarks & Future On-Device Profiling

### Linux / macOS Host (`RustCore` + `Extensions/Performance/Core`)

```bash
cd /home/deck/.gemini/antigravity/scratch/Vesper

# RustCore 14-crate tests & host benchmarks
(cd RustCore && cargo test --workspace --offline)
(cd RustCore && cargo run --release -p vesper-benchmarks --offline)

# Extensions/Performance pure C11 policy tests (ASan + UBSan)
clang -std=c11 -O2 -g -Wall -Wextra -Werror -fsanitize=address,undefined \
  -IRustCore/vesper-ffi/include -IExtensions/Performance/Core \
  Extensions/Performance/Core/vesper_perf_policy.c \
  Extensions/Performance/Tests/test_perf_policy.c \
  -o /tmp/test_perf_policy && /tmp/test_perf_policy && rm -f /tmp/test_perf_policy
```

### Physical iPhone 11 Pro Profiling Protocol (once macOS/Xcode build exists)

1. Build **Release** configuration (never Debug) using `Build/macos/build_vesper_macos.sh`.
2. Measure cold launch with **Instruments -> App Launch** (3 cold boots, report median & P95).
3. Record scroll pacing with **Instruments -> Core Animation / Time Profiler** on a 1,000-message mixed media chat (report FPS, hitch ratio, P99 frame time).
4. Record RSS & VM regions with **Instruments -> Allocations / VM Tracker** under normal use and simulated memory warning.
5. Measure thermal & power with **Instruments -> Energy Log** over 30 minutes on OLED ~50% brightness, Wi-Fi and cellular separately.
6. Record real `vesper-benchmarks` numbers directly on A13 inside a non-production debug screen or unit test target (`XCTestCase.measure`).
