# Vesper macOS / Xcode / Bazel Build Workflow

Full compilation of upstream `Telegram-iOS` (`4334a025cfdfcbf10ed5d98d5f07914797e7c19f`, `release-13.5`) into an installable iOS `.ipa` **requires macOS with Xcode and Bazel (`bazelisk`)**.

## GitHub Actions macOS Pricing & Runner Reality

| Metric | Value |
| --- | --- |
| Standard macOS runner rate (private repo) | **`$0.062 / minute`** (10× Linux multiplier; check your GitHub Billing page for current plan rates) |
| GitHub Free tier budget (private repo) | `~$12 / month` (~`2,000` Linux min = **`~194` macOS min/month**) |
| `macos-preflight` job duration | `~1–2 min` (~`$0.06–$0.12`) — **always run first!** |
| Full `Telegram-iOS` IPA build (cold) | `~45–75 min` (~`$2.80–$4.65` per IPA without cache) |
| Full `Telegram-iOS` IPA build (warm Bazel cache) | `~15–30 min` (~`$0.93–$1.86` per IPA) |
| **Upstream `versions.json` requirement** | Xcode **`27.1`**, macOS **`27`**, Bazel **`9.2.0`** |
| Standard runner compatibility | `macos-15` / `macos-26` may NOT include Xcode `27.1` — use `override_xcode_version: true` and inspect `macos-preflight` output first! |

**Budget Safety in [vesper-macos-ci.yml](../../.github/workflows/vesper-macos-ci.yml):**
- macOS jobs **never** run on `push` or `pull_request` — only on manual `workflow_dispatch`.
- Default `build_target` is **`preflight-only`** (~1 min).
- `concurrency.cancel-in-progress: true` and `timeout-minutes: 90` prevent runaway billing.
- `actions/cache@v4` persists Bazel repository & disk caches across runs.

## One-Time Secret Setup (When Ready to Publish Private Repo)

```bash
# NEVER commit TELEGRAM_API_HASH to Git or paste it in logs!
gh secret set TELEGRAM_API_HASH --repo <owner>/Vesper
# Optional (defaults to 30072531 in workflow):
gh secret set TELEGRAM_API_ID --repo <owner>/Vesper
```

Secrets are injected exclusively into a temporary `$RUNNER_TEMP/vesper-configuration.XXXXXX.json` file with `chmod 600` and deleted on exit via `trap`.

## Build Profiles

| Profile | Bazel Config | Output IPA | Strict No-WebKit Gate |
| --- | --- | --- | --- |
| `baseline` | `vesper_baseline` | `Vesper-Baseline.ipa` | No (diff baseline with WebKit retained) |
| `development` | `vesper_dev` | `Vesper-Development.ipa` | Yes (`--//Telegram:vesper_no_webkit=true`) |
| `nowebkit` | `vesper_nowebkit` | `Vesper-NoWebKit.ipa` | Yes (`otool -L` + `nm -u` fail on ANY WebKit/SafariServices/JSC/BEK ref) |
| `release` | `vesper_release` | `Vesper-Release.ipa` | Yes (`-Osize`, stripped, dSYM generated) |

## Local macOS Usage

```bash
export TELEGRAM_API_HASH="your_private_api_hash"

# Dry-run without compiling
./Build/macos/build_vesper_macos.sh nowebkit --dry-run

# Build strict No-WebKit IPA with direct+transitive Mach-O audit
./Build/macos/build_vesper_macos.sh nowebkit
```
