# Vesper Automated Verification Report (Section 22)

- **Generated (UTC):** `2026-12-26T16:18:36Z`
- **Host:** `Linux x86_64 (7.3.7-1-cachyos-deckify-custom)`
- **Summary:** **46 PASS**, **0 FAIL**, **5 BLOCKED**, **6 NOT TESTED**

> **Honesty Note:** Full Swift/Bazel compilation of upstream `Telegram-iOS` into an `.ipa` requires **macOS + Xcode + Bazel**. Physical iPhone 11 Pro (A13 Bionic) tests have **not** been executed on device and are explicitly marked `NOT TESTED`.

| ID | Category | Check | Status | Evidence |
| --- | --- | --- | --- | --- |
| `SEC-01` | Security | Secret hygiene scan (no hardcoded API hashes/tokens/keys) | **PASS** | Secret hygiene scan: PASS (127 files scanned, 0 findings) |
| `SEC-02` | Security | Config/Secrets.local.xcconfig listed in .gitignore | **PASS** | Present in .gitignore |
| `NWK-01` | No-WebKit | Static & binary No-WebKit audit (Vesper sources + compiled libs) | **PASS** | Upstream patch 0002: 55 files touched (VESPER_NO_WEBKIT flag: YES, unguarded adds: 0) |
| `UI-01` | Branding | Original Vesper PNG app icons & alternate icons generated | **PASS** | AppIcon PNGs: 18, AlternateIcons PNGs: 6 |
| `UI-02` | Localization | Resources ru.lproj / en.lproj Vesper.strings 100% key parity | **PASS** | 100% key parity (217 keys) |
| `UI-02B` | Localization | Extensions/Localization ru.lproj / en.lproj Localizable.strings 100% key parity | **PASS** | 100% key parity (152 keys) |
| `UI-03` | Swift Modules | VesperCore settings store & 19-section controller (source present; swiftc requires macOS) | **PASS** | 2 Swift file(s) present |
| `FEAT-01` | Swift Modules | Customization extension present (source present; swiftc requires macOS) | **PASS** | 5 Swift file(s) present |
| `FEAT-02` | Swift Modules | DownloadManager extension present (source present; swiftc requires macOS) | **PASS** | 1 Swift file(s) present |
| `FEAT-03` | Swift Modules | MessageTools extension present (source present; swiftc requires macOS) | **PASS** | 1 Swift file(s) present |
| `FEAT-04` | Swift Modules | SearchEngine extension present (source present; swiftc requires macOS) | **PASS** | 1 Swift file(s) present |
| `FEAT-05` | Swift Modules | MediaTools extension present (source present; swiftc requires macOS) | **PASS** | 1 Swift file(s) present |
| `FEAT-06` | Swift Modules | Performance extension present (source present; swiftc requires macOS) | **PASS** | 7 Swift file(s) present |
| `FEAT-07` | Swift Modules | SecurityCenter extension present (source present; swiftc requires macOS) | **PASS** | 1 Swift file(s) present |
| `FEAT-08` | Swift Modules | DesignSystem + Themes + Media + Localization extensions present (source present; swiftc requires macOS) | **PASS** | 5 Swift file(s) present |
| `RUST-01` | RustCore | 14-crate Cargo workspace manifest | **PASS** | 14 crates listed in RustCore/Cargo.toml |
| `RUST-02` | RustCore | cargo test --workspace (Linux host) | **PASS** | cargo test exit=0, total passed=22 |
| `RUST-03` | RustCore | aarch64-apple-ios static library libvesper_ffi.a | **PASS** | Artifacts/libs/libvesper_ffi.a (818776 bytes); /home/deck/.gemini/antigravity/scratch/Vesper/Artifacts/libs/libvesper_ffi.a: current ar archive |
| `FFI-01` | SwiftBridge | C ABI smoke test linked against libvesper_ffi.a | **PASS** | vesper ffi_c_smoke: OK |
| `OBJC-01` | ObjC iOS | FirefoxD launcher compiled arm64-apple-ios15.0 (-Werror) | **PASS** | 39184 bytes; /home/deck/.gemini/antigravity/scratch/Vesper/Artifacts/libs/VesperFirefoxDLauncher.o: Mach-O 64-bit arm64 object, flags:<\|SUBSECTIONS_VIA_SYMBOLS> |
| `OBJC-02` | ObjC iOS | WebKitShield bridge compiled arm64-apple-ios15.0 (-Werror) | **PASS** | 48624 bytes; /home/deck/.gemini/antigravity/scratch/Vesper/Artifacts/libs/VesperWebKitShieldBridge.o: Mach-O 64-bit arm64 object, flags:<\|SUBSECTIONS_VIA_SYMBOLS> |
| `OBJC-03` | ObjC iOS | SecurityCenter compiled arm64-apple-ios15.0 (-Werror) | **PASS** | 58976 bytes; /home/deck/.gemini/antigravity/scratch/Vesper/Artifacts/libs/VesperSecurityCenter.o: Mach-O 64-bit arm64 object, flags:<\|SUBSECTIONS_VIA_SYMBOLS> |
| `C11-01` | ObjC/C11 iOS | DesignSystem + Media C11 core archive (arm64-apple-ios15.0) | **PASS** | 6264 bytes; /home/deck/.gemini/antigravity/scratch/Vesper/Artifacts/libs/libvesper_design_media_arm64.a: current ar archive |
| `C11-02` | ObjC/C11 iOS | Performance C11 policy archive (arm64-apple-ios15.0) | **PASS** | 6224 bytes; /home/deck/.gemini/antigravity/scratch/Vesper/Artifacts/libs/libvesper_perf_policy_arm64.a: current ar archive |
| `HOST-01` | Host Tests | DesignSystem + Media C11 WCAG/budget host tests | **PASS** | vesper_design_media_test: ALL PASS |
| `HOST-02` | Host Tests | Performance C11 policy host tests (6/6) | **PASS** | vesper_perf_policy host tests: ALL PASSED (6/6) |
| `HOST-03` | Host Tests | WebKitShield/FirefoxD/SecurityCenter invariants audit | **PASS** | PASS: VESPER SECURITY/FIREFOXD/WEBKITSHIELD INVARIANT AUDIT PASSED (17/17 risk domains, 0 WebKit, 0 @available, 0 Safari fallback). |
| `REL-01` | Artifacts | Artifacts/SHA256SUMS.txt integrity verification | **PASS** | 14 artifact checksum(s) verified |
| `UP-01` | Upstream | Upstream Telegram-iOS git clone present | **PASS** | Telegram-iOS/.git present |
| `UP-02` | Upstream | Artifact present: Upstream/UPSTREAM_AUDIT.md | **PASS** | 7938 bytes |
| `UP-03` | Upstream | Artifact present: Upstream/DEPENDENCY_MAP.md | **PASS** | 6631 bytes |
| `UP-04` | Upstream | Artifact present: Upstream/WEBKIT_AUDIT.md | **PASS** | 13305 bytes |
| `UP-05` | Upstream | Artifact present: Upstream/patches/0001-vesper-config-and-branding.patch | **PASS** | 3271 bytes |
| `UP-06` | Upstream | Artifact present: Upstream/patches/0002-vesper-no-webkit.patch | **PASS** | 77860 bytes |
| `UP-07` | Upstream | Artifact present: Upstream/patches/0003-vesper-settings-and-rustcore-bazel.patch | **PASS** | 3547 bytes |
| `DOC-01` | Docs | Documentation present: README.md | **PASS** | 6136 bytes |
| `DOC-02` | Docs | Documentation present: STATUS.md | **PASS** | 5498 bytes |
| `DOC-03` | Docs | Documentation present: COMPATIBILITY.md | **PASS** | 3137 bytes |
| `DOC-04` | Docs | Documentation present: CHANGELOG.md | **PASS** | 3000 bytes |
| `DOC-05` | Docs | Documentation present: LICENSES.md | **PASS** | 2887 bytes |
| `DOC-06` | Docs | Documentation present: SECURITY.md | **PASS** | 5252 bytes |
| `DOC-07` | Docs | Documentation present: FEATURE_MATRIX.md | **PASS** | 12774 bytes |
| `DOC-08` | Docs | Documentation present: RUST_MIGRATION.md | **PASS** | 4222 bytes |
| `DOC-09` | Docs | Documentation present: BENCHMARKS.md | **PASS** | 7739 bytes |
| `MAC-01` | macOS Build | Build/macos/build_vesper_macos.sh --dry-run | **PASS** | DRY-RUN: Dependency report -> /home/deck/.gemini/antigravity/scratch/Vesper/Artifacts/dependency-report-nowebkit.txt (strict_nowebkit=1) |
| `MAC-02` | macOS Build | GitHub Actions macOS CI template present | **PASS** | 11519 bytes |
| `BLK-01` | Blocked (Host) | Swift compilation of VesperCore / Extensions / SwiftBridge | **BLOCKED** | Requires macOS + Xcode + swiftc + Bazel (not available on Linux x86_64) |
| `BLK-02` | Blocked (Host) | Bazel build of Vesper-Development.ipa | **BLOCKED** | Requires macOS + Xcode + swiftc + Bazel (not available on Linux x86_64) |
| `BLK-03` | Blocked (Host) | Bazel build of Vesper-NoWebKit.ipa (VESPER_NO_WEBKIT=1) | **BLOCKED** | Requires macOS + Xcode + swiftc + Bazel (not available on Linux x86_64) |
| `BLK-04` | Blocked (Host) | Bazel build of Vesper-Release.ipa | **BLOCKED** | Requires macOS + Xcode + swiftc + Bazel (not available on Linux x86_64) |
| `BLK-05` | Blocked (Host) | Post-build Mach-O/IPA dynamic framework linkage audit (otool -L) | **BLOCKED** | Requires macOS + Xcode + swiftc + Bazel (not available on Linux x86_64) |
| `DEV-01` | Device (iPhone 11 Pro) | Install & cold launch on iPhone 11 Pro (A13 Bionic, iOS 15+) | **NOT TESTED** | No physical iPhone 11 Pro connected with built Vesper .ipa |
| `DEV-02` | Device (iPhone 11 Pro) | Live MTProto login, chat list, messaging & notifications | **NOT TESTED** | No physical iPhone 11 Pro connected with built Vesper .ipa |
| `DEV-03` | Device (iPhone 11 Pro) | On-device FirefoxD external handoff (firefoxd://open-url?url=...) | **NOT TESTED** | No physical iPhone 11 Pro connected with built Vesper .ipa |
| `DEV-04` | Device (iPhone 11 Pro) | On-device WebKitShield prompt & Copy-Only fallback (no Safari auto-open) | **NOT TESTED** | No physical iPhone 11 Pro connected with built Vesper .ipa |
| `DEV-05` | Device (iPhone 11 Pro) | On-device Face ID / Keychain / Auto-lock & app-switcher blur | **NOT TESTED** | No physical iPhone 11 Pro connected with built Vesper .ipa |
| `DEV-06` | Device (iPhone 11 Pro) | On-device A13 memory footprint, thermal throttling & battery benchmark | **NOT TESTED** | No physical iPhone 11 Pro connected with built Vesper .ipa |
