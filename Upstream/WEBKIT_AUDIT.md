# Vesper — Upstream `Telegram-iOS` WebKit & Browser Audit (Phase 5: 100% Non-Test Coverage)

Full static + preprocessor-aware audit of `Telegram-iOS/` at commit `4334a025cfdfcbf10ed5d98d5f07914797e7c19f` (version `13.5`) across all `.swift`, `.h`, `.m`, `.mm`, `.c`, `.cc`, `.cpp`, `.bzl`, `.bazel`, and `BUILD` files (excluding `.git` and test suites).

## 1. Executive Summary

| Metric | Count | Status Under `VESPER_NO_WEBKIT=1` (Patch `0002`) |
|---|---:|---|
| Total non-test files matching WebKit / UIWebView / SafariServices / SSReadingList / JavaScriptCore / BUILD deps | **53** | **53 / 53 gated** |
| Shared native UIKit notice + FirefoxD handoff helper added | **1** | `submodules/Display/Source/VesperNoWebKitHandoff.swift` |
| `import WebKit` / `@preconcurrency import WebKit` / `#import <WebKit/...>` (non-test) | **20** | Gated via `#if !VESPER_NO_WEBKIT` |
| `WKWebView*` / `WK*` types (non-test) | **20** | Gated via `#if !VESPER_NO_WEBKIT` |
| `UIWebView` (non-test) | **1** | Gated (`ChatDocumentGalleryItem.swift`) |
| `import SafariServices` (non-test; **0 `SFSafariViewController`**) | **22** | Gated via `#if !VESPER_NO_WEBKIT` |
| `SSReadingList.default()?.addItem` call sites (non-test) | **10 files (12 calls)** | Gated via `#if !VESPER_NO_WEBKIT` |
| `import JavaScriptCore` (non-test) | **5** | Isolated to `WidgetRuntime/Sources/Engine/JSC/*.h` + excluded in `WidgetRuntime/BUILD` |
| Explicit Bazel `"WebKit"` / `JavaScriptCore` framework deps | **2** | Gated on `//Telegram:vesper_no_webkit_enabled` |
| `BrowserEngineKit` / `ASWebAuthenticationSession` | **0** | Absent upstream |
| `AuthenticationServices` (passkeys / login email only) | **7** | Preserved (not a browser engine) |
| `JSContext` hits in `third-party/quickjs-ng/` | **~1,700** | **QuickJS-ng**, NOT Apple `JavaScriptCore` |

> **Honesty boundary:** Linux cannot compile Swift/Bazel `Telegram-iOS` or run `otool -L` on the final `Vesper-NoWebKit.ipa`. Full direct + transitive binary verification runs in `.github/workflows/vesper-macos-ci.yml` on macOS.

---

## 2. Shared Helper Added by Patch `0002`

`submodules/Display/Source/VesperNoWebKitHandoff.swift` (picked up automatically by `submodules/Display/BUILD`'s `glob(["Source/**/*.swift"])`):
- Renders a clean, native UIKit RU/EN notice view (`makeDisabledNoticeView(feature:urlString:backgroundColor:)`) explaining that embedded web content is disabled in `Vesper-NoWebKit`.
- Routes explicit user-initiated `http`/`https` links (rejecting userinfo smuggling, CRLF, and non-`http(s)` schemes) through **`FirefoxD`** with RFC 3986 unreserved-only percent encoding (`firefoxd://open-url?url=...` → `firefox://open-url?url=...`).
- Falls back strictly to **Copy Link** (`UIPasteboard.general.string`) if FirefoxD is absent — **never auto-launches Safari**.
- Zero `WebKit`, zero `SafariServices`, zero `JavaScriptCore`.

---

## 3. Complete 53-File Remediation Table (`0002-vesper-no-webkit.patch`)

| # | Upstream File | Match Type | `#if VESPER_NO_WEBKIT` Action |
|---:|---|---|---|
| 1 | `submodules/UIKitRuntimeUtils/BUILD` | BUILD `"WebKit"` | `select({"//Telegram:vesper_no_webkit_enabled": [], "//conditions:default": ["WebKit"]})` |
| 2 | `submodules/UIKitRuntimeUtils/Source/UIKitRuntimeUtils/UIViewController+Navigation.h` | `#import <WebKit/WebKit.h>`, `WKWebsiteDataStore` | Guarded `#if !defined(VESPER_NO_WEBKIT) \|\| !VESPER_NO_WEBKIT` |
| 3 | `submodules/UIKitRuntimeUtils/Source/UIKitRuntimeUtils/UIViewController+Navigation.m` | `WKWebsiteDataStoreReinitializeAppBoundDomains`, `WKAppBoundDomains` | Guarded `#if !defined(VESPER_NO_WEBKIT) \|\| !VESPER_NO_WEBKIT` |
| 4 | `submodules/TelegramUI/Components/MessageWidget/WidgetRuntime/BUILD` | `-framework JavaScriptCore` | `flag_values = {"//Telegram:vesper_no_webkit": "False"}` + `select` + `tags = ["manual"]` |
| 5 | `submodules/TelegramUI/Components/MessageWidget/WidgetRuntime/Sources/Engine/JSC/JSCCx.h` | `#include <JavaScriptCore/...>` | Guarded `#if !defined(VESPER_NO_WEBKIT) \|\| !VESPER_NO_WEBKIT` |
| 6 | `submodules/TelegramUI/Components/MessageWidget/WidgetRuntime/Sources/Engine/JSC/JSCGlue.h` | `#include <JavaScriptCore/...>` | Guarded `#if !defined(VESPER_NO_WEBKIT) \|\| !VESPER_NO_WEBKIT` |
| 7 | `submodules/TelegramUI/Components/MessageWidget/WidgetRuntime/Sources/Engine/JSC/JSCHeap.h` | `#include <JavaScriptCore/...>` | Guarded `#if !defined(VESPER_NO_WEBKIT) \|\| !VESPER_NO_WEBKIT` |
| 8 | `submodules/TelegramUI/Components/MessageWidget/WidgetRuntime/Sources/Engine/JSC/JSCPrivate.h` | `#include <JavaScriptCore/...>` | Guarded `#if !defined(VESPER_NO_WEBKIT) \|\| !VESPER_NO_WEBKIT` |
| 9 | `submodules/TelegramUI/Components/MessageWidget/WidgetRuntime/Sources/Engine/JSC/JSCValues.h` | `#include <JavaScriptCore/...>` | Guarded `#if !defined(VESPER_NO_WEBKIT) \|\| !VESPER_NO_WEBKIT` |
| 10 | `submodules/WebUI/Sources/WebAppWebView.swift` | `import WebKit`, `WKWebView` | Native `UIView` + `VesperNoWebKitHandoff` notice |
| 11 | `submodules/WebUI/Sources/WebAppController.swift` | `import WebKit`, `WK*` | Public API preserved; native notice + `loadExternal` via FirefoxD/Copy Link |
| 12 | `submodules/BrowserUI/Sources/BrowserWebContent.swift` | `import WebKit`, `SafariServices`, `WK*`, `SSReadingList` | `BrowserContent` conformance with `VesperNoWebKitHandoff` notice + FirefoxD handoff |
| 13 | `submodules/BrowserUI/Sources/BrowserDocumentContent.swift` | `import WebKit`, `SafariServices`, `WK*` | `BrowserContent` conformance with native disabled notice |
| 14 | `submodules/BrowserUI/Sources/BrowserReadability.swift` | `import WebKit`, `WK*` | Returns structured `NSError("org.vesper.nowebkit", 1001)` |
| 15 | `submodules/BrowserUI/Sources/BrowserContent.swift` | `import WebKit`, `WKBackForwardListItem` | `webItem: AnyObject?` under `VESPER_NO_WEBKIT` |
| 16 | `submodules/BrowserUI/Sources/BrowserScreen.swift` | `import WebKit`, `WKWebViewConfiguration` | `preferredConfiguration: AnyObject?` under `VESPER_NO_WEBKIT` |
| 17 | `submodules/BrowserUI/Sources/BrowserInstantPageContent.swift` | `import SafariServices`, `SSReadingList` | Guarded `#if !VESPER_NO_WEBKIT` |
| 18 | `submodules/BrowserUI/Sources/BrowserPdfContent.swift` | `import SafariServices` | Guarded `#if !VESPER_NO_WEBKIT` |
| 19 | `submodules/WebProxyTransport/Sources/WebProxyViewAttachment.swift` | `import WebKit`, `WKWebView` | `WebProxyCarrierViewHost` uses `AnyObject` (UIKit-free, cross-platform) |
| 20 | `submodules/WebProxyTransport/Sources/WebProxyWebViewCarrier.swift` | `import WebKit`, `WK*` | Fails closed (`init?` returns `nil`; MTProto unaffected) |
| 21 | `submodules/WebProxyTransport/Sources/WebProxyWebViewHardening.swift` | `import WebKit`, `WKWebViewConfiguration` | Minimal CSP policy descriptor only |
| 22 | `submodules/TelegramUI/Sources/WebProxyCarrierWindowHost.swift` | `import WebKit`, `WKWebView` | Conforms to `WebProxyCarrierViewHost` (`AnyObject`) no-op |
| 23 | `submodules/BotPaymentsUI/Sources/BotCheckoutWebInteractionControllerNode.swift` | `import WebKit`, `WK*` | Native `VesperNoWebKitHandoff` notice + FirefoxD handoff |
| 24 | `submodules/GameUI/Sources/GameControllerNode.swift` | `import WebKit`, `WK*` | Native `VesperNoWebKitHandoff` notice + FirefoxD handoff |
| 25 | `submodules/InstantPageUI/Sources/InstantPageWebEmbedNode.swift` | `import WebKit`, `WK*` | Native `VesperNoWebKitHandoff` notice + FirefoxD handoff |
| 26 | `submodules/GalleryUI/Sources/Items/ChatDocumentGalleryItem.swift` | `import WebKit`, `WK*`, `UIWebView` | Native `VesperNoWebKitHandoff` notice |
| 27 | `submodules/GalleryUI/Sources/Items/ChatExternalFileGalleryItem.swift` | `import WebKit` | Guarded `#if !VESPER_NO_WEBKIT` |
| 28 | `submodules/GalleryUI/Sources/GalleryController.swift` | `import SafariServices`, `SSReadingList` | Guarded `#if !VESPER_NO_WEBKIT` |
| 29 | `submodules/TelegramUniversalVideoContent/Sources/WebEmbedPlayerNode.swift` | `import WebKit`, `WK*` | Native `VesperNoWebKitHandoff` notice + FirefoxD handoff |
| 30 | `submodules/TelegramUniversalVideoContent/Sources/GenericEmbedImplementation.swift` | `import WebKit`, `WK*` | No-op disabled stub (no WebView) |
| 31 | `submodules/TelegramUniversalVideoContent/Sources/TwitchEmbedImplementation.swift` | `import WebKit`, `WK*` | No-op disabled stub (`isTwitchVideoUrl` returns `false`) |
| 32 | `submodules/TelegramUniversalVideoContent/Sources/VimeoEmbedImplementation.swift` | `import WebKit`, `WK*` | No-op disabled stub (no WebView) |
| 33 | `submodules/TelegramUniversalVideoContent/Sources/YoutubeEmbedImplementation.swift` | `import WebKit`, `WK*` | No-op disabled stub (no WebView) |
| 34 | `submodules/AttachmentUI/Sources/AttachmentContainer.swift` | `import WebKit`, `WKWebView` | `findWebViewAncestor` guarded `#if !VESPER_NO_WEBKIT` |
| 35 | `submodules/DebugSettingsUI/Sources/DebugController.swift` | `import WebKit`, `WKWebsiteDataStore` | Cache-clear action guarded `#if !VESPER_NO_WEBKIT` |
| 36 | `submodules/SettingsUI/Sources/Data and Storage/WebBrowserSettingsController.swift` | `import WebKit`, `WKWebsiteDataStore` | Cookie/cache-clear actions guarded `#if !VESPER_NO_WEBKIT` |
| 37 | `submodules/InstantPageUI/Sources/InstantPageControllerNode.swift` | `import SafariServices`, `SSReadingList` | Guarded `#if !VESPER_NO_WEBKIT` |
| 38 | `submodules/InstantPageUI/Sources/InstantPageGalleryController.swift` | `import SafariServices` | Guarded `#if !VESPER_NO_WEBKIT` |
| 39 | `submodules/InstantPageUI/Sources/InstantPageReferenceControllerNode.swift` | `import SafariServices` | Guarded `#if !VESPER_NO_WEBKIT` |
| 40 | `submodules/TelegramUI/Components/Chat/ChatRecentActionsController/Sources/ChatRecentActionsControllerNode.swift` | `import SafariServices`, `SSReadingList` | Guarded `#if !VESPER_NO_WEBKIT` |
| 41 | `submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift` | `import SafariServices`, `SSReadingList` | Guarded `#if !VESPER_NO_WEBKIT` |
| 42 | `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/Actions/ProfileMessageHandler.swift` | `import SafariServices`, `SSReadingList` | Guarded `#if !VESPER_NO_WEBKIT` |
| 43 | `submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift` | `import SafariServices`, `SSReadingList` | Guarded `#if !VESPER_NO_WEBKIT` |
| 44 | `submodules/TelegramUI/Sources/Chat/ChatControllerLoadDisplayNode.swift` | `import SafariServices` | Guarded `#if !VESPER_NO_WEBKIT` |
| 45 | `submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift` | `import SafariServices` | Guarded `#if !VESPER_NO_WEBKIT` |
| 46 | `submodules/TelegramUI/Sources/Chat/ChatControllerNavigationButtonAction.swift` | `import SafariServices` | Guarded `#if !VESPER_NO_WEBKIT` |
| 47 | `submodules/TelegramUI/Sources/Chat/ChatControllerOpenLinkContextMenu.swift` | `import SafariServices`, `SSReadingList` (×3) | Guarded `#if !VESPER_NO_WEBKIT` |
| 48 | `submodules/TelegramUI/Sources/Chat/ChatControllerOpenPeer.swift` | `import SafariServices` | Guarded `#if !VESPER_NO_WEBKIT` |
| 49 | `submodules/TelegramUI/Sources/Chat/ChatControllerOpenViewOnceMediaMessage.swift` | `import SafariServices` | Guarded `#if !VESPER_NO_WEBKIT` |
| 50 | `submodules/TelegramUI/Sources/Chat/ChatControllerReport.swift` | `import SafariServices` | Guarded `#if !VESPER_NO_WEBKIT` |
| 51 | `submodules/TelegramUI/Sources/Chat/ChatControllerThemeManagement.swift` | `import SafariServices` | Guarded `#if !VESPER_NO_WEBKIT` |
| 52 | `submodules/TelegramUI/Sources/ChatController.swift` | `import SafariServices` | Guarded `#if !VESPER_NO_WEBKIT` |
| 53 | `submodules/TelegramUI/Sources/TextLinkHandling.swift` | `import SafariServices`, `SSReadingList` | Guarded `#if !VESPER_NO_WEBKIT` |

## 4. Bazel Flag Integration (`Telegram/BUILD`)

Patch `0002` introduces upstream-idiomatic flags matching `Telegram/BUILD`'s `disableExtensions` pattern:
- `--//Telegram:vesper_no_webkit=true` (boolean flag, default `False`)
- `--define=VESPER_NO_WEBKIT=1` (legacy define alias)
- `selects.config_setting_group(name = "vesper_no_webkit_enabled", ...)` matches either.
- Both `UIKitRuntimeUtils/BUILD` and `WidgetRuntime/BUILD` unconditionally exclude `WebKit` / `JavaScriptCore` when enabled.

## 5. Verification Status
- Patch application (`0001` → `0002` → `0003`): **`git apply --check` PASS individually (3/3)** and **sequentially** against clean `4334a025`.
- Preprocessor-aware `#if VESPER_NO_WEBKIT=1` audit (exact comment/string lexer): **`19,712` non-test files scanned → `0` unguarded hits** (`import WebKit`, `WK*`, `UIWebView`, `import SafariServices`, `SSReadingList`, `import JavaScriptCore`, and `BUILD` framework deps).
- Directive & delimiter check across all **`59` patched files**: **`0` `#if/#endif` issues**; `VesperNoWebKitHandoff.swift`: `{} = 0, () = 0, [] = 0`. *(The only 3 raw delimiter notes are expected syntax: `BrowserScreen.swift` dual `#if/#else` `init(...) {` signature, shell `case ...)` in `prepare-build-variables-Telegram.sh`, and `Telegram/BUILD` multi-line `"""` plist template.)*
- Full macOS Swift compilation + final `.ipa` `otool -L` / `nm -u` transitive framework audit: **BLOCKED on Linux** (must pass in `.github/workflows/vesper-macos-ci.yml` `vesper-nowebkit` job).
