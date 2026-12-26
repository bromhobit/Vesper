# Vesper — Honest Project Status

> **Last updated:** 2026-12-26  
> **Host environment:** Linux `x86_64` (`clang 23.1.7`, `ld64.lld`, `rustc 1.102.0-nightly`, `iPhoneOS16.5.sdk`)  
> **Upstream base:** `TelegramMessenger/Telegram-iOS` commit `4334a025cfdfcbf10ed5d98d5f07914797e7c19f` (`release-13.5`)

## Executive Summary

**No `.ipa` has been fabricated on Linux.** Full Swift + Bazel (`9.2.0`) compilation of upstream `Telegram-iOS` into `Vesper-Development.ipa`, `Vesper-NoWebKit.ipa`, or `Vesper-Release.ipa` **requires macOS + Xcode (`27.1`) + Bazel**.

Everything that can genuinely be built, cross-compiled, linked, benchmarked, and audited on Linux `x86_64` has been implemented and verified with **0 compiler warnings, 0 secret leaks, and 0 WebKit violations**.

## Component Status Matrix

| Component | Owner / Path | Build / Verification Status | Notes |
| --- | --- | --- | --- |
| Upstream Clone & Audits | `Upstream/`, `Telegram-iOS/` | **PASS** | Shallow clone `4334a025` (`release-13.5`), branches `upstream` & `vesper-main` clean; `UPSTREAM_AUDIT.md`, `DEPENDENCY_MAP.md`, `WEBKIT_AUDIT.md` |
| Upstream Modular Patches | `Upstream/patches/0001..0003` | **PASS** | `git apply --check` PASS individually, sequentially (`0001→0002→0003`), and reverse unapply. `0002` (`77.8K`, `55` files touched) gates **53/53** non-test WebKit/SafariServices/JSC files with `VesperNoWebKitHandoff.swift` (RU/EN notice + FirefoxD/Copy-Link fallback, zero Safari auto-open) and unconditionally excludes Apple `JavaScriptCore` in `WidgetRuntime/BUILD` under `--//Telegram:vesper_no_webkit=true --define=VESPER_NO_WEBKIT=1` |
| RustCore (14 crates, Stage 2) | `RustCore/` | **PASS** | `cargo test --workspace --offline` **22/22 PASS**, 0 warnings, 0 external crates; Stage 2 SHA-256 content-addressed dedup cache, protected-content-checked escaped export, multi-chat/date/sender search w/ differential tests, resumable downloads; `libvesper_ffi.a` (`aarch64-apple-ios`, `-Z build-std=std,panic_abort`, `800K`, 36 `_vesper_*` symbols, `0` undefined `rust_eh_personality`) |
| SwiftBridge C ABI Smoke | `SwiftBridge/` | **PASS** (`ffi_c_smoke.c`); Swift **BLOCKED** | Host & `arm64-apple-ios15.0` `lld` link check PASS; `VesperFFIBridge.swift` requires macOS `swiftc` |
| FirefoxD Launcher | `FirefoxD/` | **PASS** (ObjC `arm64-apple-ios15.0`) | `-Werror`, 0 WebKit, 0 `@available`, 0 Safari auto-fallback |
| WebKitShield Policy Bridge | `WebKitShield/` | **PASS** (ObjC `arm64-apple-ios15.0`) | Pure userspace (0 Dopamine/ElleKit/RootHide), 17/17 preliminary risk-indicator domains, invariant test PASS |
| SecurityCenter | `Extensions/SecurityCenter/` | **PASS** (ObjC `arm64-apple-ios15.0`); Swift **BLOCKED** | `LAContext`, Keychain `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, 16-byte CSPRNG salt, QR guard, auth errors, redactor |
| DesignSystem, Themes, Media, L10n | `Extensions/{DesignSystem,Themes,Media,Localization}/` | **PASS** (C11 `arm64-apple-ios15.0`); Swift **BLOCKED** | `40/40` WCAG 2.1 AA+ contrast PASS, `152/152` RU/EN key parity, `libvesper_design_media_arm64.a` (`6.2K`) |
| Performance Engine | `Extensions/Performance/`, `BENCHMARKS.md` | **PASS** (C11 `arm64-apple-ios15.0`); Swift **BLOCKED** | `6/6` C11 host tests PASS, `libvesper_perf_policy_arm64.a` (`6.1K`); measured Linux host benchmarks vs A13 targets vs `NOT TESTED` device rows |
| VesperCore & Customization | `VesperCore/`, `Extensions/Customization/`, `Resources/` | **PASS** (assets/L10n/static); Swift **BLOCKED** | **78/78** RGB PNG app/alt icons, **217/217** RU/EN `Vesper.strings` key parity, 19/19 settings sections |
| Power-User Extensions | `FEATURE_MATRIX.md`, `Extensions/{DownloadManager,MessageTools,SearchEngine,MediaTools}/` | **PASS** (static/FFI alignment); Swift **BLOCKED** | 10/10 clients × 9/9 columns; 7/7 `vesper_ffi.h` hooks verified; strict `protectedContent` compliance |
| Build, Scripts, CI & Checksums | `build.sh`, `Build/macos/`, `Scripts/`, `Artifacts/`, `.github/workflows/` | **PASS** | `./build.sh all`, `check_secrets.py` (0 findings), `verify_no_webkit.py` (0 violations), `SHA256SUMS.txt` (14 entries) |

## Automated Section 22 Test Summary

Run `python3 Tests/run_vesper_tests.py --root .` to regenerate [Tests/TEST_REPORT.md](Tests/TEST_REPORT.md) and `Tests/test_report.json`.

- **PASS:** Host builds, cross-compiled `aarch64-apple-ios` & `arm64-apple-ios15.0` static libraries, RustCore tests, C11/ObjC invariant & smoke tests, secret hygiene, No-WebKit source & binary audits, localization parity, icons, upstream audits, modular patches, docs, CI template.
- **BLOCKED (Host limitation — Linux `x86_64`):** Swift compilation (`swiftc`), Bazel builds for `Vesper-Development.ipa`, `Vesper-NoWebKit.ipa`, `Vesper-Release.ipa`, and `otool -L` audit of final `.ipa` Mach-O executable.
- **NOT TESTED (Hardware limitation — no connected device):** Install/cold launch, live MTProto login/messaging, on-device FirefoxD handoff, on-device WebKitShield prompt & Copy-Only fallback, Face ID/Keychain/auto-lock, and A13 Bionic memory/thermal/battery measurements on physical **iPhone 11 Pro**.

## Remaining Required Work on macOS

1. Create/push private GitHub repo (after explicit owner confirmation) and set `TELEGRAM_API_HASH` via `gh secret set TELEGRAM_API_HASH`.
2. Run `.github/workflows/vesper-macos-ci.yml` with `build_target: preflight-only` (~1 min) first to inspect installed Xcode/SDKs/Bazel vs `versions.json` (`Xcode 27.1`, `Bazel 9.2.0`).
3. Run `build_target: nowebkit` (or `both`) with `--//Telegram:vesper_no_webkit=true --define=VESPER_NO_WEBKIT=1` and verify `dependency-report-nowebkit.txt` (`otool -L` + `nm -u`) reports **`TOTAL_FORBIDDEN_MACH_O_VIOLATIONS=0`**.
4. Install `Vesper-NoWebKit.ipa` on a physical **iPhone 11 Pro (A13 Bionic)** and execute all `DEV-01..DEV-06` runtime & Instruments benchmarks.
