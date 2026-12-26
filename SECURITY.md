# VESPER — Security Model & Threat Analysis

**Version:** 0.1.0 (Phase 1 Foundation)  
**Target Device:** iPhone 11 Pro (`iPhone12,3`, Apple A13 Bionic, 4 GiB RAM, iOS 18.5 / `22F76`)  
**License:** MIT (clean-room extensions; zero GPL code copied from external UA tweaks; preserves upstream Telegram-iOS licensing boundaries)

---

## 1. Threat Model & Non-Negotiable Invariants

1. **Zero Custom Cryptography:** Vesper preserves Telegram's official MTProto implementation untouched. Local PIN verification uses Apple `CommonCrypto` (`CC_SHA256`) with a 16-byte `SecRandomCopyBytes` CSPRNG salt and constant-time comparison, stored inside the iOS Keychain with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.
2. **Zero Secret Logging:** Session keys, auth tokens, QR login tokens, phone numbers, and query parameters (`token=`, `auth=`, `session=`, `key=`, `password=`, `secret=`, `code=`) are scrubbed by `VesperSecurityCenter redactPotentialSecrets:` and never logged or written to diagnostics.
3. **Honest Prior-Incident Context (No Unproven Attribution):** Historical device observations recorded `81` `401 AUTH_KEY_UNREGISTERED` events on iOS (`2026-12-26 12:35:36–37`) and `27` `401 SESSION_REVOKED` RPC responses on Telegram Desktop (`12:37:30–31`). Those observations **do NOT prove device compromise or WebKit causation**. Vesper treats the 17 third-party domains extracted from prior logs strictly as **preliminary risk-indicator domains** for offline blocklist matching — never visited and never attributed as proven exploitation.
4. **No Jailbreak Dependency:** `WebKitShield/VesperWebKitShieldBridge` and `FirefoxD/VesperFirefoxDLauncher` run purely in userspace with **zero Dopamine, ElleKit, or RootHide dependency**.
5. **No Safari Auto-Fallback:** When `FirefoxD` is absent or fails to launch, Vesper copies the validated link to the clipboard (`VesperFirefoxDLaunchStatusUnavailableNoSafariFallback`) and **never** silently launches Safari, `SFSafariViewController`, or `WKWebView`.

---

## 2. `VESPER_NO_WEBKIT=1` & Transitive WebKit Boundary

- **Vesper extensions (`Extensions/SecurityCenter/`, `FirefoxD/`, `WebKitShield/`):** **ZERO `WebKit` imports**, **ZERO `WebKit.framework` linkage**, **ZERO `@available(...)` calls** (compatible with Linux Theos `clang 11.1.0` + `iPhoneOS16.5.sdk` where `libclang_rt.ios.a` is absent).
- **Upstream `Telegram-iOS` note:** Full upstream `Telegram-iOS` references `WebKit` in optional modules (in-app browser, payment/login web views, bots/mini-apps). The `Vesper-NoWebKit.ipa` Bazel profile strips/gates direct WebKit entry points; final Mach-O linkage MUST be verified by `Scripts/verify_no_webkit.py` on macOS CI before claiming zero transitive `WebKit.framework` linkage.

---

## 3. Core Security Controls

### 3.1 `Extensions/SecurityCenter/` (`VesperSecurityCenter.{h,m}`)
- **Biometrics & Local PIN:** `LAContext` (`LAPolicyDeviceOwnerAuthenticationWithBiometrics`) + Keychain salted SHA-256 PIN verifier (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
- **Auto-Lock & Privacy:** Configurable `autoLockTimeout` (default `60 s`), `appSwitcherBlurEnabled` (default `YES`), `hideNotificationPreviews` (default `YES`), per-account (`lockedAccountIDs`) and per-chat (`lockedChatIDs`) locks.
- **Session Monitor:** Compares non-reversible `sessionHash` sets across authorization snapshots (`detectNewSessionsFromSnapshot:`) to alert on newly added devices without storing raw auth keys.
- **QR Login Guard:** `validateQRAuthURI:userApproved:outReason:` accepts only `tg://login?token=` and requires explicit user confirmation when `requireConfirmForQRLogin == YES`.
- **MTProto Auth Error Classifier:** Safe structured handling for `FLOOD_WAIT` (honors server retry delay), `SESSION_REVOKED`, `AUTH_KEY_UNREGISTERED`, `AUTH_KEY_DUPLICATED`, and `SESSION_PASSWORD_NEEDED`.

### 3.2 `FirefoxD/` (`VesperFirefoxDLauncher.{h,m}`)
- Verified bundle identifiers from `NEON-Browser`:
  - Build 13 primary: `org.firefoxd.ios.gecko` (real Mozilla Gecko `164.0a1`, zero WebKit, zero BrowserEngineKit)
  - Legacy pre-Build-13: `org.neonbrowser.ios.gecko`
- Verified URL schemes:
  - `firefoxd://open-url?url=<RFC3986-encoded-http(s)-url>` (preferred)
  - `firefox://open-url?url=<RFC3986-encoded-http(s)-url>` (alias)
- Guarantees: explicit user gesture required, ad/auto/redirect launches rejected, RFC 3986 unreserved-only nested query encoding (blocks parameter injection), rapid-relaunch rate limit (`1.5 s`), fail-closed confirmation callback, zero cookies/auth/session forwarding, Copy-Link fallback when missing (never Safari).

### 3.3 `WebKitShield/` (`VesperWebKitShieldBridge.{h,m}`)
- Standalone userspace link evaluator supporting 5 decisions: `Allow`, `Deny`, `RequireConfirmation`, `OpenExternal`, `CopyOnly`.
- Defenses: max URL length (`4096`), control & Unicode bidi override/isolate stripping/rejection (`U+200E/200F`, `U+202A–202E`, `U+2066–2069`), `userinfo@` credential smuggling rejection, `http`/`https`-only scheme guard, redirect-loop bound (`max 3`), exact `.`-boundary domain matching (prevents `evil-example.com` vs `example.com`), punycode (`xn--`) copy-only warning, and all **17 preliminary risk-indicator domains** (never bypassed by user allowlist).
