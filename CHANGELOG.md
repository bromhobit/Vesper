# Changelog

All notable changes to **Vesper** will be documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project uses semantic versioning (`0.x.y` pre-release).

## [0.1.0] - 2026-12-26 (Initial Foundation)

### Added
- Project structure and gitignored local secret configuration (`Config/Vesper.xcconfig`, `Config/Secrets.example.xcconfig`; `Config/Secrets.local.xcconfig` excluded from Git).
- `RustCore/` 14-crate Cargo workspace with C ABI v1 header (`RustCore/vesper-ffi/include/vesper_ffi.h`), host tests, host benchmarks (`vesper-benchmarks`), and `aarch64-apple-ios` static library (`libvesper_ffi.a`).
- `SwiftBridge/` wrapper, module map, Bazel BUILD file, and host C ABI smoke test (`ffi_c_smoke.c`), plus `RUST_MIGRATION.md`.
- `VesperCore/` (`VesperSettingsStore.swift`, 19-section `VesperSettingsController.swift`) and `Extensions/Customization/`.
- Original non-Telegram **Vesper** app icons and alternate icons (`Resources/`), plus Russian and English localization files.
- `Extensions/DesignSystem/`, `Extensions/Themes/` (5 WCAG AA+ presets including true `#000000` AMOLED Black), `Extensions/Media/` (bounded A13 media policies), `Extensions/Localization/` (`ru.lproj` / `en.lproj` 152 keys each), and verified C11 host tests & `arm64-apple-ios15.0` static archive.
- `Extensions/DownloadManager/`, `Extensions/MessageTools/`, `Extensions/SearchEngine/`, `Extensions/MediaTools/`, and `FEATURE_MATRIX.md`.
- `Extensions/Performance/` (5 modes, thermal/memory throttling, lazy init, bounded GCD queues) and `BENCHMARKS.md`.
- `Extensions/SecurityCenter/` (`LAContext`, Keychain `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, PIN, session monitor, QR login guard, MTProto auth error classification), standalone userspace `WebKitShield/` (17 preliminary risk-indicator domains, zero jailbreak deps), `FirefoxD/` external handoff launcher (zero Safari auto-open), and `SECURITY.md`.
- `Upstream/` shallow clone audits (`UPSTREAM_AUDIT.md`, `DEPENDENCY_MAP.md`, `WEBKIT_AUDIT.md`) and modular patches (`0001` config/branding, `0002` `VESPER_NO_WEBKIT=1`, `0003` settings & RustCore Bazel hooks).
- Unified build entrypoint (`build.sh`), reproducible macOS/Xcode/Bazel workflow (`Build/macos/`), GitHub Actions template (`.github/workflows/vesper-macos-ci.yml`), secret hygiene scanner (`Scripts/check_secrets.py`), No-WebKit static & binary verifier (`Scripts/verify_no_webkit.py`), benchmark runner (`Benchmarks/run_benchmarks.sh`), automated Section 22 test runner (`Tests/run_vesper_tests.py`), and `Artifacts/SHA256SUMS.txt`.

### Phase 5 Additions (Complete 100% No-WebKit Patch, Budget-Safe macOS CI, Stage 2 RustCore)
- Completed `Upstream/patches/0002-vesper-no-webkit.patch` (`77.8 KB`, `55` files touched) gating **53/53** non-test WebKit/SafariServices/JavaScriptCore files in `Telegram-iOS` (`4334a025`), adding `VesperNoWebKitHandoff.swift` (RU/EN native notice + FirefoxD/Copy-Link fallback, zero Safari auto-open), and excluding Apple `JavaScriptCore` in `WidgetRuntime/BUILD` under `--//Telegram:vesper_no_webkit=true --define=VESPER_NO_WEBKIT=1`.
- Added `VESPER_CONFIG_JSON` reader to `Upstream/patches/0001-vesper-config-and-branding.patch`.
- Upgraded `.github/workflows/vesper-macos-ci.yml` and `Build/macos/` with pinned upstream `4334a025`, manual-only `workflow_dispatch` macOS jobs (`preflight-only` default, `macos-15`/`macos-26`/`macos-27`, `override_xcode_version`), `timeout-minutes: 90`, `concurrency` cancel-in-progress, Bazel caching, separate `vesper-baseline` & `vesper-nowebkit` jobs, ephemeral `0600` `$RUNNER_TEMP/vesper-configuration.json`, and strict `otool -L` + `nm -u` Mach-O WebKit gate generating `dependency-report.txt`.
- Upgraded `Scripts/verify_no_webkit.py` to inspect `Upstream/patches/0002-vesper-no-webkit.patch` for unguarded imports and report touched file count.
- Advanced `RustCore/` Stage 2: FIPS 180-4 SHA-256 (`vesper-core`), `ContentAddressedCache` dedup & eviction metrics (`vesper-cache`), protected-content refusal & CSP/XSS-escaped exports (`vesper-export`), multi-chat/date/sender search with differential tests (`vesper-search`), and resumable downloads w/ hardened filename sanitization (`vesper-downloads`). `cargo test --workspace --offline`: **22/22 PASS**; `libvesper_ffi.a` (`800K`, `-Z build-std=std,panic_abort`, `0` undefined `rust_eh_personality`, `36` exported `_vesper_*` symbols).

### Known Limitations
- Full Swift/Bazel compilation of upstream `Telegram-iOS` into `.ipa` packages (`Vesper-Development.ipa`, `Vesper-NoWebKit.ipa`, `Vesper-Release.ipa`) is **BLOCKED** on Linux and requires macOS + Xcode + Bazel.
- Physical **iPhone 11 Pro (A13 Bionic)** runtime, thermal, battery, Face ID, MTProto login, and FirefoxD launch tests are **NOT TESTED** in this environment.
