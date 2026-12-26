# VESPER — System Architecture

## 1. Design Philosophy
**Vesper** is a native iOS Telegram client derived from upstream [`TelegramMessenger/Telegram-iOS`](https://github.com/TelegramMessenger/Telegram-iOS), engineered for **iPhone 11 Pro (`iPhone12,3`, Apple A13 Bionic, 4 GB RAM, OLED 60 Hz, iOS 18.5 / 22F76)** with zero mandatory jailbreak dependency.

Core architectural invariants:
1. **Upstream Visual & Behavioral Fidelity:** Stock `TelegramUI`, `Display`, `AsyncDisplayKit`, `ChatListUI`, `ChatController`, `TelegramCore`, `Postbox`, `SwiftSignalKit`, and `MTProtoKit` remain the primary client foundation. All Vesper features live under **Settings → Vesper** (`Настройки → Vesper`) and modular overlays (`Upstream/patches/`, `VesperCore/`, `Extensions/`), preserving clean upstream rebases.
2. **Zero Custom Cryptography:** Upstream `MTProtoKit` and standard Apple Keychain / iOS Data Protection (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`) are preserved verbatim. Rust migration never replaces MTProto or invents crypto primitives.
3. **Gradual, Evidence-Driven Rust Migration (`RustCore/`):** 14 modular Cargo crates compiled as a single `aarch64-apple-ios` static library (`libvesper_ffi.a`) behind a panic-safe C ABI (`RustCore/vesper-ffi/include/vesper_ffi.h`) and `SwiftBridge/`. Every migrated module follows an 11-step differential/shadow verification protocol with instant rollback.
4. **Hard `VESPER_NO_WEBKIT=1` Isolation:** Eliminates `WKWebView`, `SFSafariViewController`, Mini Apps / WebApps, and embedded remote browsers in the `NoWebKit` build profile, routing user-initiated links through `WebKitShield` policy + `FirefoxD` (with Copy Link fallback and **never** automatic Safari launch).
5. **Jailbreak Independence:** Zero hard linkage to Dopamine, ElleKit, or RootHide. `WebKitShield` URL/domain risk policies run purely in-process via `RustCore` (`vesper-security`).

---

## 2. Layered Architecture

```
+-----------------------------------------------------------------------+
|  Telegram-iOS Upstream UI (Display / AsyncDisplayKit / TelegramUI)    |
|  ChatListUI · ChatController · MediaPlayer · Settings -> Vesper (19)  |
+-----------------------------------+-----------------------------------+
                                    |
+-----------------------------------v-----------------------------------+
|  VesperCore & Extensions (Swift / Objective-C, modular overlays)      |
|  - Customization (AMOLED, density, icons, 1-tap Stock Telegram reset) |
|  - DownloadManager (queue, filters, dedup, protectedContent aware)    |
|  - MessageTools & SearchEngine (bookmarks, tags, regex, export)       |
|  - MediaTools (AVFoundation + VideoToolbox + PiP)                     |
|  - SecurityCenter (Face ID/PIN, auth-list monitor, QR guard)          |
|  - Performance (5 modes + thermal/memory pressure governor)           |
|  - FirefoxD Launcher + WebKitShield Policy Bridge (0 WebKit, 0 JB)    |
+-----------------------------------+-----------------------------------+
                                    |
+-----------------------------------v-----------------------------------+
|  SwiftBridge (VesperFFIBridge.swift + module.modulemap + C ABI)       |
|  Explicit lifetimes · Zero-panic boundary · Bounded queues            |
+-----------------------------------+-----------------------------------+
                                    |
+-----------------------------------v-----------------------------------+
|  RustCore (14-crate Cargo Workspace -> libvesper_ffi.a arm64 iOS)     |
|  vesper-core · vesper-ffi · vesper-cache · vesper-search              |
|  vesper-storage · vesper-downloads · vesper-media · vesper-security   |
|  vesper-filters · vesper-export · vesper-indexer · vesper-network     |
|  vesper-diagnostics · vesper-benchmarks                               |
+-----------------------------------+-----------------------------------+
                                    |
+-----------------------------------v-----------------------------------+
|  Upstream Telegram Engine (MTProtoKit · TelegramCore · Postbox)       |
|  Preserved verbatim for cloud sync, auth, E2EE, and MTProto security  |
+-----------------------------------------------------------------------+
```

---

## 3. External Link & `VESPER_NO_WEBKIT=1` Data Flow

```
User Tap on Link
      |
      v
[1] Gesture Verification (automatic / programmatic / ad-SDK opens -> DENY)
      |
      v
[2] RustCore::vesper-security (URL normalization, Unicode/IDN punycode,
    homograph/bidi/userinfo checks, 17 preliminary risk-indicator domains)
      |
      +-- DENY -------------------> Blocked alert (reason + sanitized host)
      +-- COPY_ONLY --------------> Copy sanitized URL to pasteboard
      +-- REQUIRE_CONFIRMATION ---> Preview real normalized domain & full URL
      |                                 | (explicit user confirm)
      v                                 v
[3] FirefoxD Handoff (`firefoxd://open-url?url=...` -> `firefox://open-url?url=...`)
      - Zero cookies / zero auth keys / zero session headers
      - If FirefoxD unavailable -> Copy Link prompt (NEVER auto-open Safari)
```

---

## 4. Build Topology (Linux x86_64 vs macOS / Xcode)

Because upstream `Telegram-iOS` is a multi-hundred-module Swift + Bazel + Xcode project, build responsibilities are split honestly and reproducibly:

| Component | Linux x86_64 Host | macOS + Xcode + Bazel |
|---|---|---|
| `RustCore/` (`cargo test`, benchmarks, `aarch64-apple-ios` `libvesper_ffi.a`) | **Compiled & Verified** | Consumes prebuilt or rebuilds |
| `FirefoxD/` & `WebKitShield/` Objective-C static libs (`arm64-apple-ios15.0`) | **Compiled & Verified** | Linked into app target |
| Upstream `Telegram-iOS` clone, dependency & WebKit audits, `.patch` overlays | **Verified** | Applied via `Build/macos/build_vesper_macos.sh` |
| `VesperCore/`, `SwiftBridge/`, `Extensions/` Swift compilation + `.ipa` packaging | Syntax/contract verified; full Swift/Bazel link **BLOCKED on Linux** | **Builds `Vesper-Development.ipa`, `Vesper-NoWebKit.ipa`, `Vesper-Release.ipa`** |

---

## 5. Secrets & Configuration Hygiene
- Telegram API ID (`30072531`) and private `API_HASH` live exclusively in gitignored `Config/Secrets.local.xcconfig` (templated from `Config/Secrets.example.xcconfig`) or runtime environment `TELEGRAM_API_HASH`.
- `Scripts/check_secrets.py` enforces zero secrets, zero credentials, and zero auth keys in tracked sources, logs, and exported settings.
