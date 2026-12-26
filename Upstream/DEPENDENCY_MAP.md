# Vesper — Upstream `Telegram-iOS` Dependency & Module Map

Derived directly from `Telegram-iOS/` at commit `4334a025cfdfcbf10ed5d98d5f07914797e7c19f` (version `13.5`).

## 1. Core Module Inventory

Exact paths verified in the cloned upstream tree (noting modules that live inside umbrella directories rather than directly at `submodules/<Name>`):

| Logical Module | Actual Path in `Telegram-iOS/` | Source File Count (`.swift/.h/.m/.mm`) | Role |
|---|---|---:|---|
| `TelegramCore` | `submodules/TelegramCore/` | `1127` | Core domain logic, network sync, state management |
| `TelegramEngine` | `submodules/TelegramCore/Sources/TelegramEngine/` | *(part of `TelegramCore`)* | High-level facade over `TelegramCore` operations |
| `AccountManager` | `submodules/TelegramCore/Sources/AccountManager/` | *(part of `TelegramCore`)* | Multi-account lifecycle & metadata store |
| `TelegramUI` | `submodules/TelegramUI/` | `4071` | Main app UI, chat list, chat controller, components |
| `ChatController` | `submodules/TelegramUI/Sources/ChatController.swift` (+ `AccountContext/Sources/ChatController.swift`, `TelegramUI/Components/ChatControllerInteraction/`) | *(part of `TelegramUI`)* | Conversation view controller, input, link actions |
| `ChatListUI` | `submodules/ChatListUI/` | `59` | Dialogs / chats list, folders, filters |
| `Postbox` | `submodules/Postbox/` | `317` | Local SQLite-backed persistence & reactive views |
| `SwiftSignalKit` | `submodules/SSignalKit/SwiftSignalKit/` (+ `SwiftSignalKit2`, `SwiftSignalKitTesting`) | *(under `SSignalKit/`)* | Reactive streams / promises / signals |
| `MTProtoKit` | `submodules/MtProtoKit/` *(note lowercase `t`)* | *(ObjC/C MTProto core)* | Upstream MTProto encryption & transport (**preserved verbatim**) |
| `Display` | `submodules/Display/` | `218` | Navigation stack, view controllers, presentation primitives |
| `AsyncDisplayKit` | `submodules/AsyncDisplayKit/` | `147` | Asynchronous node layout & rendering (`Texture` lineage) |
| `TelegramCallsUI` | `submodules/TelegramCallsUI/` | `155` | Voice / video call UI (`tgcalls` / `webrtc`) |
| `MediaPlayer` | `submodules/MediaPlayer/` | `40` | Audio/video playback pipeline (`AVFoundation` / VideoToolbox) |
| `MediaResources` | `submodules/MediaResources/` | `2` | Media resource descriptors & fetch integration |
| `TelegramPresentationData` | `submodules/TelegramPresentationData/` | `40` | Themes, fonts, icon resources, localization glue |
| `NotificationService` | `Telegram/NotificationService/` | `8` | Rich push decryption extension |

### Web / Browser / Settings Integration Modules Audited for Vesper

| Module | Path | Source Files | Vesper Relevance |
|---|---|---:|---|
| `BrowserUI` | `submodules/BrowserUI/` | `25` | In-app browser (`BrowserScreen`, `BrowserWebContent`, `BrowserReadability`) — gated by `VESPER_NO_WEBKIT=1` |
| `WebUI` | `submodules/WebUI/` | `21` | Mini Apps / WebApps (`WebAppWebView`, `WebAppController`) — gated by `VESPER_NO_WEBKIT=1` |
| `WebProxyTransport` | `submodules/WebProxyTransport/` | `19` | `WKWebView` transport carrier (`WebProxyWebViewCarrier`, hardening tests) — gated by `VESPER_NO_WEBKIT=1` |
| `InstantPageUI` | `submodules/InstantPageUI/` | `139` | Instant View (`InstantPageWebEmbedNode`, `SSReadingList`) — web embeds gated by `VESPER_NO_WEBKIT=1` |
| `GameUI` | `submodules/GameUI/` | `3` | HTML5 bot games (`GameControllerNode`) — gated by `VESPER_NO_WEBKIT=1` |
| `BotPaymentsUI` | `submodules/BotPaymentsUI/` | `35` | Bot checkout webview (`BotCheckoutWebInteractionControllerNode`) |
| `UIKitRuntimeUtils` | `submodules/UIKitRuntimeUtils/` | `20` | **Links `WebKit` directly** (`UIViewController+Navigation.{h,m}`) for `WKWebsiteDataStoreReinitializeAppBoundDomains` & `WKAppBoundDomains` |
| `SettingsUI` | `submodules/SettingsUI/` | — | Legacy settings screens + `WebBrowserSettingsController.swift` |
| `PeerInfoScreen` / `ProfileScreen` | `submodules/TelegramUI/Components/PeerInfo/{PeerInfoScreen,ProfileScreen}/` | — | **Primary Settings screen entry points** (`PeerInfoSettingsItems.swift`, `PeerInfoScreenSettingsActions.swift`, `SettingsRowViews.swift`, `SettingsActions.swift`) |
| `OpenInExternalAppUI` | `submodules/OpenInExternalAppUI/` | — | External browser launcher (`OpenInOptions.swift`, already supports `firefox://open-url?url=...`; Vesper adds `firefoxd://` priority + policy bridge) |
| `WidgetRuntime` | `submodules/TelegramUI/Components/MessageWidget/WidgetRuntime/` | — | C++20 DOM runtime with `QuickJS-ng` default + optional `JSC` backend (`--define=wr_engine_jsc=1`) |

---

## 2. Top-Level Framework Graph (`Telegram/BUILD`)

```mermaid
flowchart TD
    App["Telegram (ios_application)"]
    MtProto["MtProtoKitFramework"]
    SSK["SwiftSignalKitFramework"]
    Postbox["PostboxFramework"]
    Core["TelegramCoreFramework"]
    WidgetRT["WidgetRuntimeFramework (QuickJS-ng default)"]
    UI["TelegramUIFramework"]
    BoringSSL["third-party/boringssl:crypto"]
    VesperRust["RustCore: libvesper_ffi.a (proposed via patch 0003)"]

    App --> MtProto
    App --> SSK
    App --> Postbox
    App --> Core
    App --> WidgetRT
    App --> UI

    UI --> MtProto
    UI --> SSK
    UI --> Postbox
    UI --> Core
    UI --> WidgetRT
    UI --> BoringSSL
    UI -.-> VesperRust
```

---

## 3. Patch & Extension Attachment Points

| Vesper Capability | Upstream Attachment File | Patch |
|---|---|---|
| Display name `Vesper`, `firefoxd` query scheme | `Telegram/BUILD` (`AppNameInfoPlist`, `TelegramInfoPlist`) | `0001-vesper-config-and-branding.patch` |
| API ID/HASH & non-Telegram branding from config | `build-system/prepare-build-variables-Telegram.sh` / `Config/Secrets.local.xcconfig` | `0001-vesper-config-and-branding.patch` |
| `firefoxd://` external browser entry | `submodules/OpenInExternalAppUI/Sources/OpenInOptions.swift` | `0001-vesper-config-and-branding.patch` |
| Compile-time `VESPER_NO_WEBKIT=1` gating (`WebAppWebView`, `BrowserWebContent`, `UIKitRuntimeUtils`) | `submodules/UIKitRuntimeUtils/BUILD`, `UIViewController+Navigation.{h,m}`, `submodules/WebUI/Sources/WebAppWebView.swift`, `submodules/BrowserUI/Sources/BrowserWebContent.swift` | `0002-vesper-no-webkit.patch` |
| `Настройки → Vesper` entry point | `submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/{PeerInfoScreen.swift,PeerInfoSettingsItems.swift,PeerInfoScreenSettingsActions.swift}` | `0003-vesper-settings-and-rustcore-bazel.patch` |
| `RustCore` (`libvesper_ffi.a`) + `SwiftBridge` Bazel hook | `Telegram/BUILD` (`TelegramUIFramework`) | `0003-vesper-settings-and-rustcore-bazel.patch` |
