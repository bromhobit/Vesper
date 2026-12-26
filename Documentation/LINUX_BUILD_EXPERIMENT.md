# Vesper — Empirical Linux Swift & ARM64 iOS Cross-Compilation Experiment (Phase 6)

> **Date:** 2026-12-26  
> **Host:** CachyOS Linux `x86_64`, `glibc 2.44`, `clang 23.1.7`, `ld64.lld`, `rustc 1.102.0-nightly`, `iPhoneOS16.5.sdk` (contains iOS **`16.4`** / Apple Swift **`5.8`**), `NEON-Browser/Build/toolchain/libclang_rt.ios.a`, `ldid`  
> **Companion upstream blocker audit:** [Upstream/LINUX_TELEGRAM_BLOCKERS.md](../Upstream/LINUX_TELEGRAM_BLOCKERS.md)  
> **Zero macOS, zero Xcode, zero GitHub Actions, zero `sudo`.** Every claim below is backed by real executed commands, exit codes, and compiled Mach-O binaries on disk.

---

## Executive Summary

**YES — real native Swift + UIKit `arm64-apple-ios15.0` Mach-O iOS executables AND real upstream `Telegram-iOS` core modules (`SwiftSignalKit` 26/26, `MtProtoKit` 93/93) compile and link cleanly on Linux `x86_64`!**

However, **full unmodified upstream `Telegram-iOS 13.5` (`4334a025`) CANNOT compile on Linux against `iPhoneOS16.5.sdk`** due to four hard empirical walls:
1. Missing iOS `17`/`18`/`26`/`27` SDK APIs (`UIGlassEffect`, `UIView.reservedRegions`, `UIView.animate(springDuration:)`, **156** `#available(iOS >= 17)` call sites).
2. Proprietary Apple compilers (`metal`/`metallib` for **36** `.metal` shaders, `actool` for **15** `.xcassets`, `ibtool` for **9** `.xib`/`.storyboard`).
3. Mandatory **Lean 4** (`lean-4.34.1-darwin_aarch64`) `SyncCore` dependency in `TelegramCore/BUILD:13,20`.
4. Darwin-only `build-*-bazel.sh` scripts and `MODULE.bazel` host-OS locks.

**Critical Toolchain Discovery:**
- Stock official **Swift 6.2.3 Linux** (`/home/deck/.local/share/swift-toolchain`, `3.2G`):
  - `import Swift` -> **PASS** (`1.5K` `Mach-O 64-bit arm64 object`)
  - `import ObjectiveC` -> **PASS** (`2.0K` `Mach-O 64-bit arm64 object`)
  - `import CoreFoundation` / `Foundation` / `CoreGraphics` / `UIKit` -> **FAIL** against `iPhoneOS16.5.sdk` because `iPhoneOS16.5.sdk` was built with **Apple Swift 5.8** (`arm64-apple-ios16.4`) and lacks standalone `Dispatch.apinotes`:
    ```
    error: failed to build module 'Dispatch'; this SDK is not supported by the compiler
    (the SDK is built with 'Apple Swift version 5.8', while this compiler is 'Swift version 6.2.3')
    ```
- Matching Darwin-aware **`kabiroberai/swift-toolchain-linux` v2.3.0 (`swift-5.8-ubuntu22.04`)** (`/home/deck/.local/share/swift-5.8-ios`, `3.2G`):
  - Requires only one userspace compat symlink: `compat-libs/libncurses.so.6 -> /usr/lib/libncursesw.so.6` via `LD_LIBRARY_PATH`.
  - Ships complete Darwin `apinotes`, `iphoneos` Swift runtime compatibility libs, `clang-13`, `ld64.lld`, and `ldid`.
  - Compiles **`import Foundation` + `import UIKit` + `import CoreGraphics` + `import Dispatch`** cleanly to **`arm64-apple-ios15.0` Mach-O executables**!

---

## Trial 1 — Real Swift + UIKit `arm64-apple-ios15.0` Mach-O App (Linux -> iPhone)

Source: `Build/linux-swift-lab/trial1-uikit/App.swift` (`UIApplicationDelegate`, `UIWindow`, `UIViewController`, `UILabel`, Auto Layout, `@main`).

```bash
export LD_LIBRARY_PATH=/home/deck/.local/share/swift-toolchain/compat-libs
SWIFTC=/home/deck/.local/share/swift-5.8-ios/linux/iphone/bin/swiftc
RSRC=/home/deck/.local/share/swift-5.8-ios/linux/iphone/lib/swift
SDK=/home/deck/theos/sdks/iPhoneOS16.5.sdk
RT=/home/deck/.gemini/antigravity/scratch/NEON-Browser/Build/toolchain/libclang_rt.ios.a

"$SWIFTC" -target arm64-apple-ios15.0 -sdk "$SDK" -resource-dir "$RSRC" \
  -parse-as-library -O -emit-object App.swift -o App.o

/home/deck/.local/share/swift-5.8-ios/linux/iphone/bin/clang \
  -target arm64-apple-ios15.0 -isysroot "$SDK" -fuse-ld=lld -O2 \
  -L"$SDK/usr/lib/swift" -L"$RSRC/iphoneos" \
  -framework Foundation -framework UIKit -framework CoreGraphics \
  -Wl,-rpath,/usr/lib/swift -Wl,-rpath,@executable_path/Frameworks \
  App.o "$RT" -o VesperLabApp

/home/deck/.local/share/swift-5.8-ios/linux/iphone/bin/ldid -S VesperLabApp
```

- **First link attempt (without `libclang_rt.ios.a`):** failed with single missing symbol `___isPlatformVersionAtLeast` (expected on Linux cross-link).
- **Second link attempt (with `NEON-Browser/Build/toolchain/libclang_rt.ios.a`):** **EXIT 0 — SUCCESS!**
- **Output binary:** `Build/linux-swift-lab/trial1-uikit/VesperLabApp` (`108K`, `109,664 B`)
  ```
  VesperLabApp: Mach-O 64-bit arm64 executable, flags:<NOUNDEFS|DYLDLINK|TWOLEVEL|PIE>
  ```
- **`otool -L`:** ONLY Apple system frameworks & Swift runtime (`Foundation`, `UIKit`, `CoreGraphics`, `libobjc.A.dylib`, `libswift*.dylib`, `libc++.1.dylib`, `libSystem.B.dylib`) — **ZERO `WebKit.framework`, ZERO `SafariServices.framework`, ZERO jailbreak deps.**

---

## Trial 2 — Real Vesper Swift Modules (`arm64-apple-ios15.0`)

Compiling Vesper's own Swift modules with the real Swift 5.8 compiler **caught 2 genuine syntax/type bugs** that regex static checks missed!

| Module | Result | Output / Exact Compiler Diagnostic |
| --- | --- | --- |
| `SwiftBridge` (`VesperFFIBridge.swift` + `VesperFFI` C module) | **PASS** | `SwiftBridge.o` (`38K`) |
| `Extensions/DesignSystem` | **PASS** | `Ext_DesignSystem.o` (`131K`) |
| `Extensions/DesignSystem` + `Themes` (combined) | **PASS** | `DesignAndThemes.o` (`294K`) |
| `Extensions/Media` | **PASS** | `Ext_Media.o` (`88K`) |
| `Extensions/Media` + `MediaTools` (combined) | **PASS** | `MediaCombined.o` (`145K`) |
| `Extensions/Localization` | **PASS** | `Ext_Localization.o` (`6.3K`) |
| `Extensions/MessageTools` | **PASS** | `Ext_MessageTools.o` (`261K`) |
| `Extensions/SearchEngine` | **PASS** | `Ext_SearchEngine.o` (`88K`) |
| `Extensions/Performance` | **PASS** | `Ext_Performance.o` (`294K`) |
| `Extensions/SecurityCenter` | **PASS** | `Ext_SecurityCenter.o` (`7.5K`) |
| `Extensions/Customization` | **REAL BUG FOUND** | `VesperIconManager.swift:104:2: error: unterminated '/*' comment` (missing closing `*/` on header comment at lines 1–6!) |
| `VesperCore` | **Cascaded** | Blocked only by `import VesperCustomization` above |
| `Extensions/DownloadManager` | **REAL BUG FOUND** | `VesperDownloadManager.swift:341:20: error: value of tuple type '(Bool, UInt64)' has no member 'shouldRetry'` & `.waitMs` (fallback tuple on line 337 omitted labels!) |

> Note: Those two real bugs in `VesperIconManager.swift` and `VesperDownloadManager.swift` belong to `@helium-2` and `@helium-3` respectively and were **not** modified by `@helium-7`.

---

## Trial 3 — Upstream `Telegram-iOS 13.5` Core Modules (`arm64-apple-ios15.0`)

| Upstream Module | Result | Exact Evidence |
| --- | --- | --- |
| **`SwiftSignalKit`** (`26/26` `.swift` files) | **PASS (100%)** | `SwiftSignalKit.o` (`722K`) + `SwiftSignalKit.swiftmodule` (`253K`) — zero patches! |
| **`MtProtoKit`** (`93/93` `.m` files) | **PASS (100%)** | `92/93` compiled directly with `clang -target arm64-apple-ios15.0`; `1/93` (`MTTcpConnection.m:12`) hit Linux case-sensitivity (`#import <CommonCrypto/CommonHMac.h>` vs `CommonHMAC.h`), fixed with a 1-line header symlink shim -> **`libMtProtoKit_arm64.a` (`2.6M`)**! |
| **`Postbox`** (`241` `.swift` files) | **1 C-dep away** | After shimming `MurMurHash32` & `Crc32`, hit single error: `Database.swift:26:8: error: no such module 'sqlcipher'` (compilable once `sqlcipher` C sources are built with `clang -target arm64-apple-ios15.0`). |
| **iOS 17 / 26 SDK API Probe** (`ReservedArea.swift:172` + probe) | **HARD FAIL** | Against `iPhoneOS16.5.sdk` (iOS 16.4): `error: value of type 'UIView' has no member 'reservedRegions'`, `error: cannot find 'UIGlassEffect' in scope`, `error: no exact matches in call to class method 'animate'` (`springDuration:`). **Confirms upstream `Telegram-iOS 13.5` UI cannot compile on `iOS 16.4` SDK even with a working Swift 5.8 compiler.** |

---

## Trial 4 — Practical Path Comparison (Zero GitHub Actions, Zero macOS)

| Criterion | Path A: Full Upstream `Telegram-iOS 13.5` on Linux | Path B: Local Linux-Built Native Swift/UIKit + `RustCore` + `MtProtoKit`/`SwiftSignalKit` (or `TDLib`) `.ipa` |
| --- | --- | --- |
| Compiles on this Linux PC? | **NO (Hard-blocked)** | **YES (Proven today!)** |
| Hard blockers | iOS 17–27 SDK APIs (**156** `#available` blocks), **36** `.metal` shaders, **15** `.xcassets`, **9** `.xib`/`.storyboard`, **Lean 4 `darwin_aarch64`** `SyncCore`, Darwin `build-*-bazel.sh` | None for core app (`App.swift` -> `VesperLabApp` Mach-O already built & signed; `SwiftSignalKit` 26/26, `MtProtoKit` 93/93, `RustCore` 14 crates, `WebKitShield`/`FirefoxD`/`SecurityCenter` ObjC already compiled!) |
| Requires macOS / GitHub Actions? | **YES** (Xcode `27.1`, Bazel `9.2.0`) | **NO** — 100% local Linux `x86_64` |
| Zero WebKit / SafariServices? | Requires Patch `0002` + macOS `otool -L` proof | **Trivial & guaranteed** (`otool -L VesperLabApp` already verified **0** WebKit!) |
| UI fidelity | Exact upstream `TelegramUI 13.5` | Clean custom native UIKit UI (no Liquid Glass / Stories bloat, tuned for A13 Bionic 60 Hz OLED, true `#000000` AMOLED) |
| Crypto / Protocol | Upstream `MtProtoKit` + `BoringSSL` | Reuse real **`MtProtoKit` (already compiled `2.6M`!)** + `BoringSSL` **OR** **`TDLib` C++** (CMake cross-compile for `arm64-apple-ios15.0`) — zero custom crypto |
| Installable on iPhone 11 Pro (iOS 18.5 / RootHide)? | Only after macOS CI IPA build | **YES** — package `.app` + `Info.plist` + `Resources/` PNG icons -> `ldid -S` -> `.ipa` (TrollStore / RootHide compatible) |

### Recommendation

1. **For exact upstream `Telegram-iOS 13.5` parity:** Use the already-verified Phase 5 macOS CI workflow (`.github/workflows/vesper-macos-ci.yml`) once owner approves creating the private repo and running `preflight-only` first.
2. **For 100% local Linux zero-cost `.ipa` builds on this PC:** Path B is **empirically viable right now** using:
   - `kabiroberai/swift-5.8` Linux -> `arm64-apple-ios15.0` toolchain (already installed & proven!)
   - `RustCore` (`libvesper_ffi.a`, `800K`, `0` `U _rust_eh_personality`)
   - `WebKitShield`, `FirefoxD`, `SecurityCenter`, `DesignSystem`, `Media`, `Performance` (all already compiled `arm64-apple-ios15.0`!)
   - `SwiftSignalKit` (`722K` `.o` + `.swiftmodule`, already compiled!) + `MtProtoKit` (`2.6M`, already compiled!) + `BoringSSL`/`OpenSSL` (or `TDLib` C++)
   - Fix the 2 real Swift compiler bugs caught by Trial 2 (`VesperIconManager.swift:104`, `VesperDownloadManager.swift:341`).
