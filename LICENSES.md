# Third-Party Licenses & Attribution

Vesper is an independent open-source project built as a modular extension layer and patch set targeting upstream `Telegram-iOS`.

## Vesper Original Components

| Component | Path(s) | License |
| --- | --- | --- |
| Vesper Build, Scripts & Tests | `build.sh`, `Build/`, `Scripts/`, `Tests/`, `Benchmarks/` | MIT |
| Vesper RustCore & SwiftBridge | `RustCore/`, `SwiftBridge/` | GPL-2.0-or-later (zero external Cargo crates; matches upstream `Telegram-iOS` license compatibility) |
| Vesper Security, FirefoxD & WebKitShield Bridge | `Extensions/SecurityCenter/`, `FirefoxD/`, `WebKitShield/` | MIT (clean-room userspace policy bridge; zero jailbreak runtime deps) |
| Vesper Core UI, Themes, Media & Feature Modules | `VesperCore/`, `Extensions/`, `Resources/` | MIT (original non-Telegram assets & code) |

## Upstream Telegram-iOS

- **Repository:** `https://github.com/TelegramMessenger/Telegram-iOS`
- **License:** GNU General Public License v2.0 (GPL-2.0) — exact commit, version, and bundled third-party library licenses are audited in [Upstream/UPSTREAM_AUDIT.md](Upstream/UPSTREAM_AUDIT.md).
- **Important:** Vesper keeps the upstream `Telegram-iOS` clone separate in `Telegram-iOS/` (gitignored) and distributes its integration strictly as modular patches (`Upstream/patches/`) and independent extension modules. Any distributed combined binary incorporating GPL-2.0 `Telegram-iOS` code must comply with GPL-2.0 terms, including corresponding source availability.
- **Branding:** Vesper is an **independent, unofficial** client and is **not** affiliated with or endorsed by Telegram FZ-LLC. Original Vesper icons are generated locally (`Resources/generate_vesper_icons.py`) and contain no Telegram trademarks or logo geometry.

## External Interoperability References

- **FirefoxD / Gecko iOS (`org.firefoxd.ios.gecko` / legacy `org.neonbrowser.ios.gecko`):** Invoked solely as an external iOS app via public URL schemes (`firefoxd://open-url?url=...` / `firefox://open-url?url=...`). No browser binaries or cookies are bundled or shared.
- **WebKitShield Policy Design:** Clean-room independent userspace link-evaluation rules informed by the user's `WebKitShield` policy design, with zero Dopamine, ElleKit, RootHide, or MobileSubstrate code or runtime dependencies.

## Feature Research Policy

- Public feature research summarized in [FEATURE_MATRIX.md](FEATURE_MATRIX.md) (covering Swiftgram, Nicegram, AyuGram, NekoX, Nekogram, exteraGram, iMe, Telegram X, 64Gram, and Unigram) informs original clean-room implementations only. No closed-source code or proprietary assets are copied.

## Rust Crates

- Host and iOS static library dependencies for `RustCore/` are declared in `RustCore/Cargo.toml` and each crate's `Cargo.toml`. Inspect `Cargo.lock` and `cargo license` / `cargo metadata` before redistributing compiled binaries.
