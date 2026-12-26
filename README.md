# Vesper

**Independent, unofficial iOS Telegram client architecture built around upstream `Telegram-iOS`, a 14-crate Rust core (`RustCore/`), strict No-WebKit link safety (`VESPER_NO_WEBKIT=1`), standalone userspace `WebKitShield` policy, and safe external `FirefoxD` browser handoff.**

> **Honesty & Build Boundary:** Full Swift/Bazel compilation of upstream `Telegram-iOS` into an installable `.ipa` (`Vesper-Development.ipa`, `Vesper-NoWebKit.ipa`, `Vesper-Release.ipa`) **requires macOS + Xcode + Bazel (`bazelisk`)**. No `.ipa` is fabricated on Linux. Physical **iPhone 11 Pro (A13 Bionic)** runtime testing is marked `NOT TESTED`.

> **Disclaimer:** Vesper is an **independent, unofficial** project not affiliated with or endorsed by Telegram FZ-LLC. All app icons and branding are original. Vesper does **not** implement custom MTProto cryptography and does **not** bypass `protectedContent`, paid media, or disappearing messages.

## Key Capabilities

- **RustCore (`RustCore/`):** 14-crate zero-external-dependency Cargo workspace (`vesper-core`, `vesper-ffi`, `vesper-cache`, `vesper-search`, `vesper-storage`, `vesper-downloads`, `vesper-media`, `vesper-security`, `vesper-filters`, `vesper-export`, `vesper-indexer`, `vesper-network`, `vesper-diagnostics`, `vesper-benchmarks`). Exposes 36 `_vesper_*` C ABI v1 symbols (`RustCore/vesper-ffi/include/vesper_ffi.h`) with `catch_unwind` FFI safety.
- **No-WebKit & Safe External Handoff (`FirefoxD/`, `WebKitShield/`):** Compile-time `VESPER_NO_WEBKIT=1` gating against `WKWebView`, `UIWebView`, `JavaScriptCore`, `SFSafariViewController`, and `BrowserEngineKit`. Pure userspace link-safety bridge (zero Dopamine/ElleKit/RootHide dependency) with 17 preliminary risk-indicator domains, IDN/bidi/userinfo checks, and Copy-Link fallback when `FirefoxD` (`org.firefoxd.ios.gecko` / legacy `org.neonbrowser.ios.gecko`) is unavailable — **never** auto-launches Safari.
- **Security Center (`Extensions/SecurityCenter/`):** Face ID / Touch ID (`LAContext`), salted SHA-256 local PIN in Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), auto-lock, per-account/chat locks, app-switcher blur, notification privacy, session diff monitor, QR login guard, MTProto auth error classification, and secret redaction.
- **Native Vesper Settings & Customization (`VesperCore/`, `Extensions/Customization/`, `Resources/`):** Versioned configuration v1, 19 settings sections (`Настройки → Vesper`), original non-Telegram RGB PNG app icons & alternate icons, RU/EN localization parity, secret-stripping JSON import/export, and `Restore Original Telegram UI`.
- **Design System, Themes & Media (`Extensions/DesignSystem/`, `Extensions/Themes/`, `Extensions/Media/`, `Extensions/Localization/`):** 5 WCAG 2.1 AA+ themes (including true `#000000` AMOLED Black), bounded A13 media budgets, and 152-key RU/EN localization.
- **Power-User Extensions (`Extensions/DownloadManager/`, `Extensions/MessageTools/`, `Extensions/SearchEngine/`, `Extensions/MediaTools/`):** Batch/exportable media downloads (strict `protectedContent` compliance), bookmarks/notes/own-message edit history/export (HTML/JSON/TXT/PDF), bounded regex & RustCore search, and native AVFoundation + VideoToolbox media adapter.
- **Performance Engine (`Extensions/Performance/`):** 5 modes (`PERFORMANCE`, `BALANCED`, `BATTERY_SAVER`, `ULTRA_LIGHT`, `THERMAL_PROTECTION`), `NSProcessInfoThermalState` & memory pressure throttling, bounded GCD lanes, SQLite WAL batching, and A13 Bionic tuning policies.

## Quick Start (Linux x86_64 Build & Verify)

```bash
# Build RustCore (host + aarch64-apple-ios libvesper_ffi.a), ObjC/C11 iOS libs,
# run all host tests, secret scan, No-WebKit audit, and regenerate Artifacts/SHA256SUMS.txt
./build.sh all

# Run RustCore host benchmarks (Linux x86_64 — NOT iPhone 11 Pro measurements)
./Benchmarks/run_benchmarks.sh

# Run full automated Section 22 verification & generate Tests/TEST_REPORT.md
python3 Tests/run_vesper_tests.py --root .
```

## Building the iOS `.ipa` (macOS + Xcode + Bazel)

```bash
# Supply private Telegram API hash via env or gitignored Config/Secrets.local.xcconfig
export TELEGRAM_API_HASH="your_private_api_hash"

# Dry-run or build one of: development | nowebkit | release | all
./Build/macos/build_vesper_macos.sh nowebkit --dry-run
./Build/macos/build_vesper_macos.sh nowebkit
```

See [Build/macos/README.md](Build/macos/README.md) and [.github/workflows/vesper-macos-ci.yml](.github/workflows/vesper-macos-ci.yml).

## Secrets Configuration

- Commit-safe defaults: [Config/Vesper.xcconfig](Config/Vesper.xcconfig), [Config/Secrets.example.xcconfig](Config/Secrets.example.xcconfig).
- Private local overrides: `Config/Secrets.local.xcconfig` (**gitignored — never commit**).
- Automated check: `python3 Scripts/check_secrets.py --root .`

## Key Documentation

| Document | Purpose |
| --- | --- |
| [STATUS.md](STATUS.md) | Honest build, test, blocked, and not-tested status dashboard |
| [ARCHITECTURE.md](ARCHITECTURE.md) | System architecture and module boundaries |
| [SECURITY.md](SECURITY.md) | Threat model, `VESPER_NO_WEBKIT=1`, Keychain, FirefoxD & WebKitShield |
| [FEATURE_MATRIX.md](FEATURE_MATRIX.md) | 10-client public feature comparison (9 columns) |
| [RUST_MIGRATION.md](RUST_MIGRATION.md) | 5-stage RustCore migration & 11-step differential verification |
| [BENCHMARKS.md](BENCHMARKS.md) | Measured Linux host benchmarks vs A13 targets vs `NOT TESTED` device rows |
| [COMPATIBILITY.md](COMPATIBILITY.md) | Host/iOS/device/FirefoxD/upstream compatibility |
| [CHANGELOG.md](CHANGELOG.md) | Release notes |
| [LICENSES.md](LICENSES.md) | Licenses & upstream GPL-2.0 attribution |
| [Tests/TEST_REPORT.md](Tests/TEST_REPORT.md) | Automated Section 22 verification report |
| [Upstream/UPSTREAM_AUDIT.md](Upstream/UPSTREAM_AUDIT.md) | Pinned upstream `Telegram-iOS` audit (commit `4334a025`, `release-13.5`) |
| [Upstream/DEPENDENCY_MAP.md](Upstream/DEPENDENCY_MAP.md) | Upstream module dependency map |
| [Upstream/WEBKIT_AUDIT.md](Upstream/WEBKIT_AUDIT.md) | Complete upstream WebKit / Mini Apps / InstantView audit |
