# Vesper — Phase 4 Independent Verification Report

- **Date:** 2026-12-26
- **Auditor:** `verifier` (independent read-only audit; zero source/build files modified)
- **Workspace Root:** `/home/deck/.gemini/antigravity/scratch/Vesper/`
- **Host Environment:** Linux `x86_64`, Clang / LLD, Rust (`aarch64-apple-ios`), Theos `iPhoneOS16.5.sdk`
- **Audited Claims:** Swarm reports `#174`–`#184`

## Overall Verdict: **PASS (Phase 4.5 Final Sign-Off — VSP-01 FIXED)**

All required directories, **14** RustCore crates, **11** root documents, **14/14** SHA-256 checksums, **3/3** upstream patches (`git apply --check` clean against `4334a025`), **46/46** automated host tests (`0 FAIL`, `5 BLOCKED`, `6 NOT TESTED`), secret scans, No-WebKit source scans, `FirefoxD/` no-Safari-fallback invariant, `WebKitShield/` zero-jailbreak invariant, `protectedContent` compliance, and the **`VSP-01`** `-Z build-std=std,panic_abort` rebuild of `libvesper_ffi.a` (`785,992` B, **`0` `U _rust_eh_personality`**, `arm64-apple-ios15.0` link smoke **PASS**) **PASS**.

No `.ipa` or `.deb` has been fabricated on Linux; `Build/macos/build_vesper_macos.sh` refuses Linux builds cleanly (`exit 10`).

---

## 1. Directory & Document Completeness (Section 23)

- **Required directories (26/26 OK):** `Upstream/`, `Telegram-iOS/`, `VesperCore/`, `RustCore/` (**14 crates**: `vesper-{benchmarks,cache,core,diagnostics,downloads,export,ffi,filters,indexer,media,network,search,security,storage}`), `SwiftBridge/`, `Extensions/{DownloadManager,MessageTools,SearchEngine,MediaTools,SecurityCenter,Customization,Performance,DesignSystem,Themes,Media,Localization}/`, `FirefoxD/`, `WebKitShield/`, `Config/`, `Resources/`, `Benchmarks/`, `Tests/`, `Scripts/`, `Documentation/`, `Build/`, `Artifacts/`.
- **Required root files (12/12 OK):** `build.sh` (`10,352` B), `README.md` (`6,136` B), `STATUS.md` (`5,429` B), `ARCHITECTURE.md` (`6,510` B), `FEATURE_MATRIX.md` (`12,774` B), `SECURITY.md` (`5,252` B), `RUST_MIGRATION.md` (`4,222` B), `BENCHMARKS.md` (`7,331` B), `COMPATIBILITY.md` (`3,137` B), `CHANGELOG.md` (`3,000` B), `LICENSES.md` (`2,887` B), `.gitignore` (`328` B).
- **No fake `.ipa`/`.deb` files:** `find` returned **0** `.ipa`/`.deb` artifacts in `Vesper/`.
- **Sibling repositories untouched:**
  - `/home/deck/.gemini/antigravity/scratch/NEON-Browser`: clean `git status`.
  - `/home/deck/.gemini/antigravity/scratch/WebKitShield-0.5`: clean (no git changes / untouched).
  - `/home/deck/.gemini/antigravity/scratch/webkit-shield-roothide`: retains only pre-existing local Codex worktree files prior to this run.

---

## 2. Independent Re-execution

| Check | Result | Output Summary |
|-------|--------|----------------|
| `python3 Scripts/check_secrets.py` | **PASS** | `125` files scanned, `0` findings |
| `python3 Scripts/verify_no_webkit.py` | **PASS** | `58` source files, `0` artifacts, `0` violations; Patch `0002` present (`VESPER_NO_WEBKIT` flag: YES) |
| `git -C Telegram-iOS status --short` | **PASS** | Clean at `4334a025cfdfcbf10ed5d98d5f07914797e7c19f` (`0` dirty lines) |
| `git -C Telegram-iOS apply --check` | **PASS** | `3/3` OK (`0001-vesper-config-and-branding.patch`, `0002-vesper-no-webkit.patch`, `0003-vesper-settings-and-rustcore-bazel.patch`) |
| `python3 Tests/run_vesper_tests.py` | **PASS** | **`46 PASS, 0 FAIL, 5 BLOCKED, 6 NOT TESTED`** |
| `(cd Artifacts && sha256sum -c SHA256SUMS.txt)` | **PASS** | **`14/14 OK`** |
| `bash Build/macos/build_vesper_macos.sh` | **PASS** | Honestly refuses Linux host (`BLOCKED: macOS host required`, `EXIT=10`) |

---

## 3. Static Library & Binary Audit (`Artifacts/libs/`)

| Archive | Size | Arch (`llvm-lipo -info`) | Members | `_vesper_*` Defined | Forbidden Undefs |
|---------|------|--------------------------|---------|---------------------|------------------|
| `libvesper_ffi.a` | `785,992` B | `arm64` | `2` | **`36`** | **`0` (CLEAN)** (`0` `U _rust_eh_personality`; `1` internal `T` stub; links `ffi_c_smoke.c` to `libSystem.B.dylib` only) |
| `libvesper_objc_ios.a` | `152,360` B | `arm64` | `3` | `0` (ObjC classes) | **`0`** (CLEAN; uses `LAContext`, Keychain `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, `CC_SHA256`, Foundation/UIKit) |
| `libvesper_design_media_arm64.a` | `6,264` B | `arm64` | `2` | `7` | **`0`** (CLEAN) |
| `libvesper_perf_policy_arm64.a` | `6,224` B | `arm64` | `1` | `0` (`vperf_*` C11) | **`0`** (CLEAN) |

All **36** `_vesper_*` C ABI symbols declared in `vesper_ffi.h` are verified present in `libvesper_ffi.a` (`cache`, `diagnostics`, `downloads`, `export`, `ffi`, `network`, `perf`, `runtime`, `search`, `security`, `storage`).

---

## 4. Security, Honesty & Hygiene Audit

- **Secrets / credentials / private keys / LAN IPs / `/Users/` paths** (excluding upstream `Telegram-iOS/`): **0 matches (PASS)**.
- **`.gitignore`:** Explicitly ignores `Config/Secrets.local.xcconfig` (`line 2`).
- **`Config/`:** `Secrets.example.xcconfig` and `Secrets.local.xcconfig` contain placeholder `REPLACE_WITH_PRIVATE_TELEGRAM_API_HASH` / `$(TELEGRAM_API_HASH)` (no API hash committed). *(Numeric `VESPER_TELEGRAM_API_ID = 30072531` noted in `VSP-02`.)*
- **`FirefoxD/VesperFirefoxDLauncher.m`:** Confirmed **ZERO** automatic Safari fallback (`_safariFallbackUsed = NO`, returns `VesperFirefoxDLaunchStatusUnavailableNoSafariFallback` / `OpenFailedNoSafariFallback`, copies link instead).
- **`WebKitShield/VesperWebKitShieldBridge.{h,m}`:** Confirmed **ZERO** `ElleKit`, `RootHide`, `libroot`, `CydiaSubstrate`, `Dopamine`, `MobileSubstrate`, `dlopen`, or `WebKit` dependencies.
- **`protectedContent` / TTL / paid rights compliance:** Confirmed hard compliance invariants in `Extensions/DownloadManager/VesperDownloadManager.swift:224` and `Extensions/MessageTools/VesperMessageTools.swift:3`; **0** bypass code found.
- **License audit (`RustCore/Cargo.lock`):** `14` local workspace crates, `GPL-2.0-or-later` (matching upstream `Telegram-iOS`), **`0` external copyleft/unreviewed crates**.
- **Honesty audit (`STATUS.md`, `BENCHMARKS.md`):** Explicitly states no `.ipa` was fabricated on Linux, separates measured Linux `x86_64` host benchmarks from A13 targets and `NOT TESTED` device rows, notes Patch `0002` is partial (20 remaining `WKWebView` files), and never claims Theos compiles Swift `Telegram-iOS`.

### Audit Findings Resolution (Phase 4.5 Verified)

| ID | Severity | Status | Location | Verification Evidence |
|----|----------|--------|----------|-----------------------|
| **VSP-01** | **Medium** | **FIXED** | `Artifacts/libs/libvesper_ffi.a` (`build.sh` `rust-ios`) | Rebuilt with `-Z build-std=std,panic_abort --offline`: shrunk `6,401,624` B → **`785,992` B** (`2` members), `U _rust_eh_personality` **`21` → `0`**, all **`36` `_vesper_*`** symbols exported, `0` other forbidden undefs, and `SwiftBridge/Tests/ffi_c_smoke.c` linked cleanly to `Mach-O 64-bit arm64 executable` (`NOUNDEFS\|DYLDLINK\|TWOLEVEL\|PIE\|HAS_TLV_DESCRIPTORS`, `libSystem.B.dylib` only). *(Note: when combining into `Telegram-iOS` on macOS, integrate via `rules_rust` if upstream Rust `std` defines `_rust_eh_personality`.)* |
| **VSP-02** | Low | Noted | `Config/Secrets.{example,local}.xcconfig` | Numeric `VESPER_TELEGRAM_API_ID = 30072531` is present in config templates (not a secret hash; `API_HASH` is properly a placeholder / env var reference, and `Secrets.local.xcconfig` is gitignored). Replace with placeholder in `Secrets.example.xcconfig` if repo will be published publicly. |
| **VSP-03** | Info | Noted | `Scripts/verify_no_webkit.py` | Reported `0` `.ipa` artifacts (expected on Linux where no `.ipa` exists). Re-run against `Vesper-NoWebKit.ipa` on macOS after finishing exclusion of the remaining `20` `WKWebView` files referenced in Patch `0002`. |
| **VSP-04** | Info | Accepted | `Artifacts/libs/libvesper_objc_ios.a` | Symbol `_OBJC_CLASS_$_VesperWebKitShieldBridge` matches naive `WebKit` substring filters; it is Vesper's own pure-Foundation class, NOT Apple's `WebKit.framework`. |

---

## 5. Unexecuted Boundaries (Do Not Assume Passed)
- **macOS / Xcode `27.1` / Bazel `9.2.0` (`BLOCKED` on Linux):** Swift compilation of `VesperCore/`, `SwiftBridge/`, `Extensions/`, upstream submodule hydration, `Vesper-{Development,NoWebKit,Release}.ipa` builds, and `otool -L` verification of the final `.ipa` Mach-O binary.
- **Physical iPhone 11 Pro (A13 Bionic, `NOT TESTED`):** App installation/cold launch, live MTProto login/messaging, on-device `FirefoxD` handoff, `WebKitShield` confirmation/copy-only prompt, Face ID/Keychain/auto-lock, and memory/CPU/thermal/battery measurements.

---

## 6. Phase 5 Pre-Publish Independent Audit

**Date:** 2026-12-26 (post `#192`–`#194`)  
**Verdict: PASS — READY FOR OWNER PUBLISH CONFIRMATION (0 Blockers, 0 Critical/High/Medium)**

### 6.1 Upstream Patches (`Upstream/patches/0001..0003`)
- `Telegram-iOS/` clean at pinned commit `4334a025cfdfcbf10ed5d98d5f07914797e7c19f` (`0` dirty lines, `0` leftover worktrees).
- **Individual `git apply --check`:** **3/3 OK** (`0001`, `0002`, `0003`).
- **Sequential real `git apply` test (`0001 → 0002 → 0003` in temporary detached worktree, incl. overlapping `Telegram/BUILD` and `PeerInfoScreen.swift`):** **3/3 OK** (`SEQUENTIAL_APPLY_ALL_3=OK`).
- **`0002-vesper-no-webkit.patch`:** touches **`55` files** (`854` added lines), includes real `submodules/Display/Source/VesperNoWebKitHandoff.swift` (RU/EN native disabled notice, RFC 3986 `firefoxd://` / `firefox://` handoff, `UIPasteboard` Copy Link fallback, **0** `SFSafariViewController` / auto-Safari fallback). `Scripts/verify_no_webkit.py`: **`PASS`** (`59` source files, `0` violations, `unguarded adds: 0`).

### 6.2 macOS CI Workflow & Build Script
- **`.github/workflows/vesper-macos-ci.yml`:** Valid YAML (`PyYAML`), pins exact upstream commit `4334a025cfdfcbf10ed5d98d5f07914797e7c19f`, **ALL macOS jobs (`macos-preflight`, `vesper-baseline`, `vesper-nowebkit`) gated strictly on `github.event_name == 'workflow_dispatch'`** (default `build_target: preflight-only`; ZERO automatic paid macOS triggers on push/PR).
- **Secrets handling:** Reads `TELEGRAM_API_HASH` exclusively from `${{ secrets.TELEGRAM_API_HASH }}`; `build_vesper_macos.sh` writes ephemeral `chmod 600` temp JSON removed via `trap cleanup EXIT INT TERM`.
- **Direct + transitive Mach-O WebKit gate:** Unzips `.ipa` and executes `otool -L` + `nm -u` across every Mach-O binary (`Build/macos/build_vesper_macos.sh:239-274`).
- **Script checks:** `bash -n` **OK**; `build_vesper_macos.sh nowebkit --dry-run` **OK** (matches CI invocation lines `207` and `283`).

### 6.3 Stage 2 `RustCore/` & Checksums
- `cargo test --workspace --offline`: **`22/22 PASS`**, `0` failed, `0` ignored.
- `Artifacts/libs/libvesper_ffi.a`: **`818,776` B**, `arm64`, **`36` `_vesper_*` defined symbols**, **`0` `U _rust_eh_personality`** (SHA-256 matches `RustCore/target/aarch64-apple-ios/release/libvesper_ffi.a`: `2fd1c6121645b806ec3d26d1fd02fe9a14ad074f5d35d8bd31ce1e32b6ffbf2c`).
- `(cd Artifacts && sha256sum -c SHA256SUMS.txt)`: **`14/14 OK`**.

### 6.4 Local Git Repository Hygiene
- `git remote -v`: **EMPTY** (NOT pushed to GitHub).
- Commit: `fabef2a` (`main`), `215` tracked files (`21,107` insertions).
- **Forbidden tracked paths (`Telegram-iOS/`, `*/target/`, `Secrets.local.xcconfig`, `*.ipa`, `*.deb`):** **`0` matches (PASS)**.
- **Secrets scan (`Scripts/check_secrets.py` + `git grep`):** **`0` findings** across `127` scanned files and all `215` tracked files.

### 6.5 Remaining Unexecuted Boundaries
- macOS/Xcode/Bazel Swift compilation & final `.ipa` Mach-O `otool -L` verification (`BLOCKED` until owner approves private GitHub repo push + `workflow_dispatch`).
- Physical iPhone 11 Pro (A13 Bionic) runtime/MTProto/FirefoxD/Face ID/thermal/battery testing (`NOT TESTED`).

---

## 7. Phase 7 Independent Audit — Local Linux `Vesper-NoWebKit.ipa`

**Date:** 2026-12-26 (post `#210`–`#211`)  
**Verdict: PASS WITH FINDINGS (0 Blockers, 0 Critical/High, 1 Medium, 2 Low/Info)**

Built **100% locally on Linux `x86_64`** (zero macOS, zero GitHub push) using `swift-5.8-ios` + official `TDLib` (`61f2c63`) + `OpenSSL 3.4.1` (`a26d853`) + `RustCore` Stage 2 + `WebKitShield` + `FirefoxD` + `SecurityCenter`.

### 7.1 Checksums & Binary Integrity (`Artifacts/SHA256SUMS.txt`: **15/15 OK**)
- **`Artifacts/Vesper-NoWebKit.ipa`:** `15,681,002` B (`mode 0644`), SHA-256 `f73504c7e11c648d19384cef3c8a51334d8ace69ac47286a7c029902c3be8538` — **exact match** with `/home/deck/Загрузки/Vesper-NoWebKit.ipa`.
- **`Payload/Vesper.app/Vesper` (`51,956,960` B, `mode 0755`):**
  - `file`: `Mach-O 64-bit arm64 executable`, `NOUNDEFS|DYLDLINK|TWOLEVEL|WEAK_DEFINES|BINDS_TO_WEAK|PIE|HAS_TLV_DESCRIPTORS`
  - `LC_BUILD_VERSION`: `platform 2` (iOS), `minos 15.0`, `sdk 16.4`; `LC_RPATH`: `/usr/lib/swift`, `@executable_path/Frameworks`
  - **`otool -L` & `llvm-readobj --needed-libs`:** ONLY Apple system frameworks + `/usr/lib/swift/libswift*.dylib` — **`0` `WebKit`, `0` `SafariServices`, `0` `JavaScriptCore`, `0` `BrowserEngineKit`, `0` `ellekit`/`substrate`/`roothide`/`libroot`**.
  - **`llvm-nm -u`:** **`0`** forbidden symbols (`WKWebView`, `UIWebView`, `SFSafariViewController`, `JSContext`, `ASWebAuthenticationSession`, `WKWebsiteDataStore`, `WKContentRuleList`, `SSReadingList`, `BrowserEngine*`, `isPlatformVersionAtLeast`, `isOSVersionAtLeast`, `rust_eh_personality`, jailbreak libs).
  - **Real linked symbols (`llvm-nm -g --defined-only`):** `_td_json_client_{create,destroy,send,receive}` (`5` `_td_*` defined), `_vesper_runtime_create`, `_vesper_security_evaluate_link` (`13` `_vesper_*` defined), and **`___isPlatformVersionAtLeast`** (defined via `libclang_rt.ios.a`).
  - **`ldid -h` / `ldid -e`:** `Identifier=org.vesper.messenger`, `CodeDirectory v=20400`, SHA-256, `hashes=12587+7`, `CDHash=141b9eaedcd09d65004ae20bd4cbb8371b7306ab`, **empty `<dict/>` entitlements** (strict iOS sandbox preserved).

### 7.2 Bundle, Icons, Localizations & Launch Safety
- **`Info.plist`:** `CFBundleExecutable=Vesper`, `CFBundleIdentifier=org.vesper.messenger`, `CFBundleDisplayName=Vesper`, `0.1.0` (`1`), `MinimumOSVersion=15.0`, strict ATS (`false`/`false`/`false`), `LSApplicationQueriesSchemes=["firefoxd", "firefox"]`, `NSFaceIDUsageDescription` present, `NSPhotoLibraryAddUsageDescription` present, `VesperNoWebKit=true`, no `UIApplicationSceneManifest` (matches classic `UIWindow` in `VesperAppDelegate.swift`).
- **Icons (`14/14` verified CRC + IHDR + RGB):** `AppIcon{60,40,29,20}x{60,40,29,20}@{2,3}x.png` + `Vesper{AMOLED,Dark,Minimal}@{2,3}x.png` — all valid 8-bit RGB (`colorType=2`).
- **Localizations:** `Localizable.strings` (`152`/`152`, `diff = set()`) and `Vesper.strings` (`217`/`217`, `diff = set()`).
- **Secrets check:** `0` secrets found in `App/`, `Build/linux-ios/`, and `strings` of `Vesper`. (`VesperTDClient.swift:157` sets `setLogVerbosityLevel = 1` and stores credentials strictly in Keychain `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.)
- **Launch safety (`App/main.swift`, `VesperAppDelegate.swift`, `VesperAuthViewController.swift`, `VesperTDClient.swift`):** Clean explicit `UIApplicationMain`, classic `UIWindow` setup, no Auto Layout before `viewDidLoad`, main-thread notification dispatch, graceful `FLOOD_WAIT` timer & `CIQRCodeGenerator` QR rendering.

### 7.3 Phase 7 Findings

| ID | Severity | Location | Finding |
|----|----------|----------|---------|
| **VSP-P7-01** | **Medium** | `App/TDLib/VesperTDClient.swift:36,52` vs `Info.plist` | `loadAPIId()`/`loadAPIHash()` query `VesperTelegramAPIID`/`VesperTelegramAPIHash`, while `Info.plist` stores `"VesperTelegramApiId"` (case mismatch), so `loadAPIId()` returns `0` from `Info.plist` (Auth UI still prefills `"30072531"` and saves to Keychain cleanly). |
| **VSP-P7-02** | Low | `Scripts/check_secrets.py`, `Scripts/verify_no_webkit.py` | `check_secrets.py` timed out because `Build/tdlib-ios` (large TDLib/OpenSSL sources) is not in `SKIP_DIRS`; `verify_no_webkit.py --ipa ... --strict-binary` printed `0 source files, 0 artifacts, 0 violations` (our independent `otool -L` / `llvm-readobj` / `llvm-nm` checks directly confirmed `0` forbidden links/symbols). |
| **VSP-P7-03** | Info | `VesperAppDelegate.swift:106-110`, `VesperTDClient.swift:186-187` | Minor hardcoded Russian alert strings (`"Предупреждение безопасности"`, `"ОК"`); `shutdown()` destroys TDLib client immediately after `close` (termination-only); `.ipa` mtimes are build-time (`2026-12-26 18:53`). |

### 7.4 Unexecuted Boundaries
- Physical **iPhone 11 Pro (iOS 18.5 / A13 Bionic)** install, launch, Swift 5.8-built binary dyld startup against iOS 18.5 `/usr/lib/swift/`, live TDLib MTProto login/QR/2FA/messaging, Face ID/Keychain, FirefoxD handoff, WebKitShield prompts, and RAM/CPU/thermal behavior have **NOT** been executed yet.
