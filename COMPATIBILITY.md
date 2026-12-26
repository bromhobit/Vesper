# Vesper — Compatibility Matrix

## Build Host Compatibility

| Capability | Linux (`x86_64`) | macOS (`arm64` / `x86_64`) + Xcode + Bazel |
| --- | --- | --- |
| `RustCore` host build & `cargo test --workspace` | **SUPPORTED** | **SUPPORTED** |
| `RustCore` cross-compile (`aarch64-apple-ios` `libvesper_ffi.a`) | **SUPPORTED** | **SUPPORTED** |
| `SwiftBridge` C ABI smoke test (`ffi_c_smoke.c`) | **SUPPORTED** | **SUPPORTED** |
| `FirefoxD`, `WebKitShield`, `SecurityCenter` ObjC (`arm64-apple-ios15.0`) | **SUPPORTED** (`clang` + `iPhoneOS16.5.sdk`) | **SUPPORTED** |
| `DesignSystem` & `Media` C11 core (`arm64-apple-ios15.0`) | **SUPPORTED** (`clang` + `iPhoneOS16.5.sdk`) | **SUPPORTED** |
| Secret hygiene & static No-WebKit verification | **SUPPORTED** | **SUPPORTED** |
| Swift compilation (`VesperCore/`, `Extensions/`, `SwiftBridge/`) | **BLOCKED** (no `swiftc` for iOS) | **SUPPORTED** |
| Full upstream `Telegram-iOS` Bazel build (`.ipa`) | **BLOCKED** (no Xcode/Bazel) | **SUPPORTED** |
| Code signing, provisioning & TestFlight / IPA export | **BLOCKED** | **SUPPORTED** |

## Target Device & iOS Compatibility

| Target | Specification | Status |
| --- | --- | --- |
| Primary target device | **iPhone 11 Pro** (A13 Bionic, 4 GB RAM, 60 Hz OLED) | Design & tuning target (`NOT TESTED` on hardware) |
| Minimum iOS version | **iOS 15.0** (`arm64-apple-ios15.0`) | Enforced across ObjC/C11/Rust/Bazel builds |
| Reference SDK (Linux cross-compile) | `iPhoneOS16.5.sdk` (via Theos SDK tree) | Verified zero-warning ObjC/C11 compilation |
| Jailbreak / tweak dependency | **None** (pure userspace app; zero Dopamine/ElleKit/RootHide) | Verified by `WebKitShield` invariants & `llvm-nm` |

## External Browser Handoff (`FirefoxD`)

| Browser Target | Bundle ID | URL Scheme | Fallback Behavior |
| --- | --- | --- | --- |
| FirefoxD (Build 13, Gecko) | `org.firefoxd.ios.gecko` | `firefoxd://open-url?url=...` | Prompt / Copy Link only — **never** auto-opens Safari |
| FirefoxD (Legacy pre-13) | `org.neonbrowser.ios.gecko` | `firefox://open-url?url=...` | Prompt / Copy Link only — **never** auto-opens Safari |
| Embedded `WKWebView` / `SFSafariViewController` | Disabled under `VESPER_NO_WEBKIT=1` | N/A | Blocked at compile time & audited statically |

## Upstream Compatibility

- Based on upstream `TelegramMessenger/Telegram-iOS` commit `4334a025cfdfcbf10ed5d98d5f07914797e7c19f` (`release-13.5`, shallow clone kept separate in `Telegram-iOS/`, gitignored).
- Upstream macOS toolchain requirements from `MODULE.bazel`: Xcode `27.1`, macOS `27`, Bazel `9.2.0`, Rust `1.98.1` (`rules_rust 0.74.0`, `aarch64-apple-ios`), Go `1.24.2`, Lean `4.34.1`, `ios_minimum_os = 15.0`.
- See [Upstream/UPSTREAM_AUDIT.md](Upstream/UPSTREAM_AUDIT.md) for the exact pinned commit hash, upstream version, submodules, third-party dependencies, and Apple entitlements.
- See [Upstream/WEBKIT_AUDIT.md](Upstream/WEBKIT_AUDIT.md) for transitive WebKit boundaries in upstream `Telegram-iOS`.
- Vesper does **not** implement custom MTProto cryptography and does **not** bypass `protectedContent`, paid media, or disappearing messages.
