# Vesper — Upstream `Telegram-iOS` Audit

## 1. Snapshot Metadata

| Field | Value |
|---|---|
| Upstream repository | `https://github.com/TelegramMessenger/Telegram-iOS.git` |
| Local clone path | `Vesper/Telegram-iOS/` (`814M`, shallow `--depth 1 --single-branch`, no submodules hydrated) |
| Exact commit SHA | `4334a025cfdfcbf10ed5d98d5f07914797e7c19f` |
| Commit timestamp | `2026-11-30 22:02:37 +0400` |
| Commit subject | `Merge branch 'master' into beta` |
| Branches created | `upstream` (clean, unmodified at `4334a025...`), `vesper-main` (working branch for patches) |
| App version (`versions.json`) | `13.5` |
| Minimum iOS deployment target (`Telegram/BUILD:171`) | `15.0` |
| Submodule directories under `submodules/` | `279` |
| Third-party directories under `third-party/` | `37` |
| Default app display name (`Telegram/BUILD:646,1806`) | `Telegram` (patched to `Vesper` by `0001-vesper-config-and-branding.patch`) |

> **Honesty boundary:** Upstream `Telegram-iOS` is a multi-hundred-module Swift + ObjC + C++20 + Rust + Lean + Bazel + Xcode project. Submodules listed in `.gitmodules` (14 external repos) were **not** downloaded during the shallow Linux audit clone. Full compilation into an `.ipa` **requires macOS + Xcode + Bazel**.

---

## 2. Build Toolchain & SDK Requirements (`versions.json`, `MODULE.bazel`, `.bazelrc`)

From `Telegram-iOS/versions.json` and `Telegram-iOS/MODULE.bazel`:

| Tool | Required Version / Detail | Source |
|---|---|---|
| macOS | `27` | `versions.json` |
| Xcode | `27.1` (`deploy_xcode: 27.1`) | `versions.json` |
| Bazel | `9.2.0` (`sha256: dd466352…9587e6`) | `versions.json` |
| Rust toolchain (via `rules_rust 0.74.0`) | `1.98.1`, edition `2024`, targets `aarch64-apple-ios`, `aarch64-apple-ios-sim`, `x86_64-apple-ios` | `MODULE.bazel:56-94` |
| Go SDK (via `rules_go 0.60.0`) | `1.24.2` (used by `tgcalls` `go_sfu`) | `MODULE.bazel:203-211` |
| Lean 4 (sync core) | `v4.34.1` (`darwin_aarch64`) | `MODULE.bazel:24-30` |
| WASI SDK | `wasi-sdk-33.0` | `MODULE.bazel:14-20, 44-50` |
| CMake / Meson / Ninja / FlatBuffers | `4.1.2` / `1.6.0` / `1.12.1` / `v24.12.23` | `MODULE.bazel:268-290` |
| Bazel rules (vendored local overrides) | `rules_apple`, `rules_swift`, `apple_support`, `rules_xcodeproj` | `MODULE.bazel:223-260` |
| Local build config input | `build-input/configuration-repository` (`@build_configuration//:variables.bzl`) | `MODULE.bazel:297-301`, `build-system/prepare-build-variables-Telegram.sh` |

### Notable Upstream `13.5` Characteristics
- Upstream already ships **two** Rust crate workspaces inside `MODULE.bazel`:
  - `wallet_engine_crates` (`//third-party/wallet-engine`)
  - `mtproto_engine_crates` (`//third-party/mtproto-engine`, Rust MTProto engine alongside `submodules/MtProtoKit`)
- **Vesper policy:** Vesper preserves upstream `MtProtoKit` / MTProto cryptography verbatim and does **not** add custom crypto. `RustCore/libvesper_ffi.a` integrates strictly as an additive C-ABI static library (`0003-vesper-settings-and-rustcore-bazel.patch`).
- Notice in `MODULE.bazel` that upstream `rules_rust` uses `aarch64-apple-ios` — matching Vesper's prebuilt `RustCore/target/aarch64-apple-ios/release/libvesper_ffi.a`.

---

## 3. Third-Party Libraries & External Submodules

### External Git Submodules (`.gitmodules`, 14 entries)
- Build rules: `rules_apple` (`ali-fareed/rules_apple`), `rules_swift`, `apple_support`, `rules_xcodeproj`
- Media / Calls: `tgcalls` (`submodules/TgVoipWebrtc/tgcalls`), `libvpx`, `webrtc` (`ali-fareed/webrtc`), `dav1d`
- Core / Protocol / ML: `td` (`tdlib/td`), `mtproto-engine` (`TelegramMessenger/mtproto-engine`), `wallet-engine` (`i582/wallet-engine`), `tlottie`, `tinyasr`, `tinylid`

### Vendored Directories Under `third-party/` (37 total)
`boost_regex`, `boringssl`, `dav1d`, `flatc`, `gumbo`, `lean-runtime`, `libjxl`, `libprisma`, `libvpx`, `libyuv`, `LibYuvBinding`, `mozjpeg`, `mtproto-engine`, `ogg`, `openh264`, `opus`, `opusfile`, `quickjs-ng`, `recaptcha`, `rnnoise`, `subcodec`, `svt-av1`, `Swift2D`, `SwiftMath`, `td`, `tinyasr`, `tinylid`, `twidget`, `wallet-engine`, `wamr`, `webp`, `webrtc`, `widget-sandbox`, `wpt`, `XMLCoder`, `yasm`, `ZipArchive`.

### License Files Observed in Upstream Tree
- Root `LICENSE` / `COPYING`: **Not present** in shallow `Telegram-iOS/` checkout (upstream README links Telegram licensing requirements; `Telegram-iOS` is published under GPL-2.0-or-later historically — verify against upstream repository license notice before redistributing binaries).
- Observed third-party license/vendor files:
  - `third-party/boringssl/LICENSE`
  - `third-party/gumbo/src/LICENSE` (`VENDOR.md`)
  - `third-party/lean-runtime/{lean,libuv}/LICENSE` (`VENDOR.md`)
  - `third-party/libjxl/libjxl/LICENSE`
  - `third-party/mozjpeg/mozjpeg/LICENSE.md`
  - `third-party/quickjs-ng/LICENSE` (`VENDOR.md`)
  - `third-party/svt-av1/SVT-AV1/LICENSE{,-BSD2}.md`
  - `third-party/SwiftMath/LICENSE` (`VENDOR.md`)
  - `third-party/twidget/LICENSE` (`VENDOR.md`)
  - `third-party/wamr/LICENSE`
  - `third-party/webp/libwebp/COPYING`
  - `third-party/webrtc/{absl,fft4g}/LICENSE`
  - `third-party/widget-sandbox/VENDOR.md`
  - `third-party/wpt/LICENSE.md` (`VENDOR.md`)
  - `third-party/yasm/yasm-1.3.0/COPYING`

### Branding & API Compliance (`README.md:6-13`)
Upstream explicitly requires third-party forks to:
1. Obtain their own `api_id` / `api_hash` (Vesper reads these from gitignored `Config/Secrets.local.xcconfig` / `TELEGRAM_API_HASH`).
2. Avoid naming the app `Telegram` (Vesper uses `Vesper` and non-Telegram branding).
3. Avoid using the official paper-plane logo (Vesper uses custom generated icons in `Resources/`).
4. Study Telegram security guidelines and publish modified source code in compliance with licenses.

---

## 4. Required Apple Entitlements (`Telegram/BUILD:479-607`)

Generated dynamically by `plist_fragment(name = "TelegramEntitlements", ...)`:

| Entitlement | Scope in Upstream `Telegram/BUILD` | Needed for Personal Vesper Build? |
|---|---|---|
| `com.apple.security.application-groups` (`group.<bundle_id>`) | All builds (`lines 553-556`) | **Yes** (shared container with extensions) |
| `application-identifier` | All builds (`lines 557-558`) | **Yes** (managed by provisioning profile) |
| `aps-environment` | `development` or `production` (`lines 547-550`) | Optional (push notifications; omit if unsigned/sideload) |
| `com.apple.developer.siri` | When `telegram_enable_siri = True` (`lines 542-545`) | No |
| `com.apple.developer.icloud-services` / `icloud-container-*` / `ubiquity-kvstore-identifier` | When `telegram_enable_icloud = True` (`lines 511-529`) | No |
| `com.apple.developer.associated-domains` (`applinks:t.me`, etc.) | **Official bundle IDs only** (`ph.telegra.Telegraph`, `org.telegram.Telegram-iOS`, `lines 531-540`) | No (disabled automatically for `org.vesper.*`) |
| `com.apple.developer.in-app-payments` (Apple Pay merchants) | **Official App Store bundle ID only** (`lines 488-497`) | No |
| `com.apple.developer.pushkit.unrestricted-voip` | Official bundle IDs only (`lines 499-503`) | No |
| `com.apple.developer.carplay-messaging` | Official bundle IDs only (`lines 505-509`) | No |
| `com.apple.developer.usernotifications.communication` | Official bundle IDs only (`lines 564-568`) | No |
| `com.apple.developer.usernotifications.filtering` | `ph.telegra.Telegraph` only (`lines 570-574`) | No |
| `com.apple.developer.applesignin` | `ph.telegra.Telegraph` only (`lines 576-582`) | No |
| `com.apple.developer.background-tasks.continued-processing.gpu` | `ph.telegra.Telegraph` only (`lines 584-588`) | No |

App extensions defined in `Telegram/BUILD:2071-2080`: `ShareExtension`, `NotificationContentExtension`, `NotificationServiceExtension`, `IntentsExtension`, `WidgetExtension`, `BroadcastUploadExtension`, and conditional `WidgetRuntimeExtension` (can be disabled via `--//Telegram:disableExtensions=True`).
