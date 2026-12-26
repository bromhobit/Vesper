# Vesper — Empirical Audit: Linux x86_64 Blockers for Full Upstream `Telegram-iOS 13.5`

Measured directly on `Vesper/Telegram-iOS/` (commit `4334a025cfdfcbf10ed5d98d5f07914797e7c19f`, `versions.json`: app `13.5`, Xcode `27.1`, macOS `27`, Bazel `9.2.0`) against this Linux x86_64 host with `/home/deck/theos/sdks/iPhoneOS16.5.sdk` (**actual `SDKSettings.json`: `iOS 16.4` / `iphoneos16.4`**).

---

## 1. Exact File Counts by Extension (`40,509` total files, excluding `.git`)

| Extension / Bundle | Count | Linux Cross-Compile Impact |
|---|---:|---|
| `.swift` | `8,425` | Requires Swift 6.x toolchain + compatible iOS SDK (`16.4` fails on iOS 17–27 APIs) |
| `.h` | `5,638` | Headers (ObjC/C/C++/third-party) |
| `.c` | `5,194` | Clang-compilable in principle (many wrapped in Darwin-only `build-*-bazel.sh`) |
| `.cc` | `1,205` | C++ (primarily `webrtc`, `td`, `absl`) |
| `.m` | `979` | ObjC (`MtProtoKit` has `92` `.m` files in `Sources/`) |
| `.asm` / `.s` | `748` / `411` | Assembly (`dav1d`, `libvpx`, `ffmpeg`, `boringssl`, `svt-av1`) |
| `.cpp` | `678` | C++ (`WidgetRuntime`, `quickjs-ng`, `td`) |
| `.lean` | `206` | **Hard Darwin toolchain pin** (`lean-4.34.1-darwin_aarch64`, see §2) |
| `.mm` | `157` | ObjC++ |
| `.js` / `.ts` | `145` / `2` | Widget / web scripts |
| `.metal` | **`36`** | **macOS-only `xcrun metal` / `metallib` cryptex compiler** (across **9** modules) |
| `.strings` | `34` | Localizations |
| `.xcassets` (dirs) | **`15`** | **macOS-only `actool`** (`Assets.car` compilation) |
| `.storyboard` | **`7`** | **macOS-only `ibtool`** (main app uses `LaunchScreen.xib`; demos/Watch use storyboards) |
| `.xib` | **`2`** | **macOS-only `ibtool`** (`Telegram/Telegram-iOS/Base.lproj/LaunchScreen.xib`) |
| `.rs` | `1` | `third-party/wallet-engine/Sources/SwiftBindingsPostprocess.rs` (plus external submodules) |
| `.xcdatamodeld` / `.intentsdefinition` | `0` / `0` | None |

---

## 2. Hard macOS-Only Tool & Toolchain Blockers

### A. Unconditional `TelegramCore` Dependency on Lean 4 (`SyncCore`)
- `submodules/TelegramCore/BUILD:13,20` unconditionally depends on:
  - `//submodules/TelegramCore/SyncCore:SyncCoreBindingsSwift`
  - `//submodules/TelegramCore/SyncCore:LeanSyncCoreC`
- `MODULE.bazel:24-30` pins **only** the Darwin binary archive:
  - `https://github.com/leanprover/lean4/releases/download/v4.34.1/lean-4.34.1-darwin_aarch64.tar.zst`
- *(Linux Lean 4 `4.34.1` exists upstream from `leanprover/lean4`, so this would require patching `MODULE.bazel` + `build-system/lean/lean.bzl`.)*

### B. `MODULE.bazel` Darwin-Only Host Tool Archives & Rules
- `MODULE.bazel:15-18`: `wasi_sdk_macos` (`arm64-macos`) *(note: `wasi_sdk_linux` also exists at lines 45-49)*
- `MODULE.bazel:73-91`: `rules_rust` checksums pinned **only** for `aarch64-apple-darwin` / `x86_64-apple-darwin` hosts (no Linux host toolchain checksums)
- `MODULE.bazel:271`: `cmake-4.1.2-macos-universal.tar.gz`
- `MODULE.bazel:283`: `ninja-mac.zip`
- `build-system/bazel-rules/{apple_support,rules_apple,rules_swift,rules_xcodeproj}/`: **4 unhydrated git submodules** (empty directories in the shallow clone) that implement Darwin-centric `ios_application`, `swift_library`, `objc_library`, `actool`, `ibtool`, and codesigning rules.

### C. Proprietary Apple Compilers (No Linux Equivalent)
| Tool | Invoked By | Scope in `Telegram-iOS 13.5` |
|---|---|---|
| `xcrun metal` / `metallib` / `air-lld` | `build-system/Make/TartBuild.py:979-1005` (`MetalToolchainCryptex`) | **36 `.metal` shaders** across **9 modules**: `AnimationCompression`, `Camera`, `DrawingUI`, `MetalEngine` (`apple_resource_bundle`), `PremiumUI`, `TelegramCallsUI`, `TelegramUI`, `WallpaperBackgroundNode`, `ffmpeg` |
| `actool` | `rules_apple` resource bundling | **15 `.xcassets`** dirs (incl. `TelegramUI/Images.xcassets`, `AppIcons.xcassets`, `Icons.xcassets`, `LegacyImages.xcassets`, `CallScreenAssets.xcassets`) |
| `ibtool` | `rules_apple` launch screen / nib bundling | **2 `.xib`** (`Telegram/Telegram-iOS/Base.lproj/LaunchScreen.xib`) + **7 `.storyboard`** |
| `plutil` | `build-system/Make/{BuildEnvironment,GenerateProfiles}.py` | Plist / provisioning manipulation |
| `codesign` / `security` | `build-system/Make/{GenerateProfiles,ImportCertificates}.py` | App Store / dev signing (`ldid` handles ad-hoc/TrollStore signing on Linux) |
| `xcrun dyld_info -imports` | `build-system/Make/{ICUImportCheck,JSCImportCheck}.py` | Post-build linkage checks (`llvm-objdump` / `otool` substitutes on Linux) |
| `xcodebuild` / `simctl` / `altool` | `TestHost/*.sh`, `TartBuild.py`, `RemoteBuild.py` | Simulator tests & distribution |

### D. Third-Party `build-*-bazel.sh` Scripts Hardcoding `xcrun` / `lipo` / `darwin`
Observed in:
- `submodules/ffmpeg/Sources/FFMpeg/build-ffmpeg-bazel.sh:162,202,261` (`xcrun -sdk $XCRUN_SDK clang`, `--target-os=darwin`, `lipo`)
- `third-party/libvpx/build-libvpx-bazel.sh:41-63` (`xcrun -sdk iphoneos -find lipo`)
- `third-party/opus/build-opus-bazel.sh:55-70` (`xcrun --sdk $PLATFORM --show-sdk-path`, `arm-apple-darwin`)
- `third-party/dav1d/build-dav1d-bazel.sh:21-48` (`macos_arm64`, `darwin` cross-file)
- `third-party/libjxl/build-libjxl-bazel.sh:34-51`, `third-party/mozjpeg/build-mozjpeg-bazel.sh:29-45`, `third-party/td/build-td-bazel.sh:32-40` (target flags assume Apple SDK clang)

---

## 3. Exact iOS SDK Gap (`iOS 16.4` Host SDK vs `Telegram-iOS 13.5` / Xcode `27.1`)

The Theos SDK at `/home/deck/theos/sdks/iPhoneOS16.5.sdk/SDKSettings.json` reports:
- `DisplayName`: **`iOS 16.4`**
- `CanonicalName`: **`iphoneos16.4`**

Meanwhile, non-test `Telegram-iOS 13.5` source code contains **`156` `#available(iOS >= 17)` guards**:

| Minimum API Level | `#available` Hits | Files | Representative Files |
|---|---:|---:|---|
| `iOS 17.x+` | `51` | `28` | `WidgetKitWidget/TodayViewController.swift`, `AuthorizationSequencePhoneEntryController.swift`, `BrowserWebContent.swift`, `ComponentAccessibility.swift` |
| `iOS 18.x+` | `27` | `22` | `NotificationService.swift`, `ShareRootController.swift`, `CameraNeo.swift`, `ContactsControllerNode.swift`, `LocationMapNode.swift` |
| `iOS 26.x+` | `66` | `43` | `LiquidLensView.swift`, `DeviceMetrics.swift`, `NavigationModalContainer.swift`, `CAAnimationUtils.swift`, `DebugController.swift` |
| `iOS 27.x+` | `12` | `8` | `ReservedArea.swift`, `WindowContent.swift`, `ContextMenuCooldown.swift`, `SimPlanStatusCheck.swift`, `ScreenCaptureKitScreencastSource.swift` |

> **Why `#available` does NOT save an older SDK:** Swift still parses and typechecks the *body* of `if #available(iOS 26.0, *)` / `if #available(iOS 27.1, *)` against the active SDK. Any symbol absent from `iOS 16.4` SDK is a **hard compile error**.

Observed iOS 17–27 SDK-only APIs in `Telegram-iOS 13.5`:
- `UIGlassEffect` (**6 files, 17 hits**) & `UIGlassContainerEffect` (**4 files, 5 hits**)
- `.glassEffect(` (**7 files, 11 hits**)
- `UIView.animate(springDuration:` (`submodules/TelegramUI/Components/LiquidLens/Sources/LiquidLensView.swift:520`)
- `UIView.reservedRegions(kind:)` (`submodules/Display/Source/ReservedArea.swift:168-171`, comment explicitly notes it is iOS 27.1-only!)
- `Spring(duration:` (**13 files, 18 hits**, e.g. `ChatListFilterPresetListController.swift`)
- `AVCaptureEventInteraction` (**2 files, 4 hits**, e.g. `PGCameraVolumeButtonHandler.m`)
- `import Observation` (**7 files**), `import WidgetKit` (**2 files**), `import SwiftUI` (**59 files**), `import MetalKit` (**25 files**)
- `registerEffectViewOverrides` (`submodules/UIKitRuntimeUtils/Source/UIKitRuntimeUtils/UIViewController+Navigation.m:693`)

*(Note: `forIdentifier:` regex matched `15` files including `ASLayoutSpec.h`, so it is NOT solely `WKWebsiteDataStore(forIdentifier:)`.)*

---

## 4. Empirical Feasibility Matrix (Linux x86_64 + `iOS 16.4` SDK)

| Layer / Component | Files / Deps | Linux Feasibility | Why |
|---|---|---|---|
| **Vesper `RustCore/` (`libvesper_ffi.a`)** | 14 crates, `-Z build-std=std,panic_abort` | **FEASIBLE (PROVEN)** | Compiled to `arm64`, `0` `U _rust_eh_personality`, `36` `_vesper_*` symbols |
| **Vesper ObjC/C modules (`WebKitShield`, `FirefoxD`, `SecurityCenter`, `DesignSystem`, `Performance`)** | Pure UIKit/Foundation/Security/LAContext | **FEASIBLE (PROVEN)** | Compiled cleanly `arm64-apple-ios15.0 -Werror`, `0` WebKit, `0` `@available` |
| **Standalone Swift + UIKit app** | Linux Swift 6.x + `ld64.lld` + `iOS 16.4` SDK | **VERIFY IN `helium-7` TRIAL 1–2** | No `.metal`, no `actool`, no iOS 17–27 SDK APIs |
| **Upstream `SwiftSignalKit`** | `26` `.swift` files, **0 deps** (`BUILD`) | **LIKELY FEASIBLE** | Self-contained reactive library |
| **Upstream `MtProtoKit`** | `92` `.m` files, `Foundation`/`Security`/`CFNetwork`/`libz` + `EncryptionProvider` | **LIKELY FEASIBLE (with `EncryptionProvider`)** | Pure ObjC/C, no Swift/Metal/iOS 17+ |
| **Upstream `Postbox`** | `241` `.swift` files + `sqlcipher`, `Crc32`, `SwiftSignalKit`, `CryptoUtils`, `DarwinDirStat` | **PARTIAL / EFFORTFUL** | Needs C deps compiled first + check Swift version |
| **Upstream `TDLib` (`third-party/td/`)** | C++ Telegram client engine (CMake) | **FEASIBLE (C++ cross-compile)** | Standard CMake; note submodule unhydrated in shallow clone |
| **Full upstream `TelegramCore`** | `1,127` src files + **Lean 4 `SyncCore`** + `WebProxyTransport` | **HARD-BLOCKED** | Requires Lean 4 `4.34.1` codegen + `darwin_aarch64` lock |
| **Full upstream `TelegramUI` / `Telegram-iOS 13.5` `.ipa`** | `8,425` `.swift`, `36` `.metal`, `15` `.xcassets`, `9` `.xib`/`.storyboard`, `156` `#available(iOS 17–27)` | **HARD-BLOCKED ON LINUX** | Missing `metal`/`metallib`, `actool`, `ibtool`, iOS 27.1 SDK, and Darwin `rules_apple`/Bazel |

---

## 5. Practical Conclusion

Compiling the **unmodified full upstream `Telegram-iOS 13.5` `.ipa`** locally on Linux x86_64 with `iOS 16.4` SDK is **empirically hard-blocked** by four independent walls:
1. **SDK gap:** `156` `#available(iOS 17–27)` sites referencing APIs absent from `iphoneos16.4` SDK (`UIGlassEffect`, `UIView.reservedRegions(kind:)`, `AVCaptureEventInteraction`, `Spring(duration:)`, `Observation`).
2. **Proprietary Apple compilers:** `36` `.metal` shaders (`xcrun metal`/`metallib`), `15` `.xcassets` (`actool`), `9` `.xib`/`.storyboard` (`ibtool`).
3. **Mandatory Lean 4 `SyncCore` + Darwin-pinned `MODULE.bazel`:** `lean-4.34.1-darwin_aarch64`, `cmake-macos`, `ninja-mac`, Darwin `rules_rust` checksums, and unhydrated `rules_apple`/`rules_swift` submodules.
4. **Darwin-hardcoded third-party scripts:** `ffmpeg`, `libvpx`, `opus`, `dav1d`, `libjxl`, `mozjpeg`, `td` call `xcrun`/`lipo`.

**Realistic Linux-only path (ZERO macOS, ZERO GitHub Actions):** Build a **native Vesper iOS app** targeting `arm64-apple-ios15.0` using Linux Swift 6.x + `clang` + `ld64.lld` + `ldid`, linking `RustCore` (`libvesper_ffi.a`) + `WebKitShield`/`FirefoxD`/`SecurityCenter` + either **TDLib** or **upstream `MtProtoKit` + `SwiftSignalKit` + `Postbox`**. (For full **upstream `Telegram-iOS 13.5`** UI, macOS + Xcode `27.1` + Bazel `9.2.0` remains strictly required.)
