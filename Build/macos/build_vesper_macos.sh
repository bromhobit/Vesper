#!/usr/bin/env bash
# Vesper — Reproducible macOS / Xcode / Bazel IPA Build Script
#
# IMPORTANT:
#   Full Swift/Bazel compilation of upstream Telegram-iOS into an .ipa
#   REQUIRES macOS + Xcode + Bazel/bazelisk. This script refuses to fabricate
#   an .ipa on Linux and fails cleanly with exit code 10.
#
# Pinned upstream:
#   https://github.com/TelegramMessenger/Telegram-iOS.git
#   commit: 4334a025cfdfcbf10ed5d98d5f07914797e7c19f (release-13.5)
#
# Usage:
#   ./Build/macos/build_vesper_macos.sh [baseline|development|nowebkit|release|all]
#       [--dry-run] [--skip-patches] [--override-xcode]
#
# Environment variables (NEVER commit real secrets!):
#   TELEGRAM_API_HASH          Private Telegram API hash (written to temp 0600 file, deleted on exit)
#   TELEGRAM_API_ID            Telegram API ID (default: 30072531)
#   VESPER_TELEGRAM_API_ID     Alternate API ID override (takes precedence if set)
#   VESPER_APPLE_TEAM_ID       Optional Apple Developer Team ID for signing
#   VESPER_BAZEL_BIN           Optional path to bazelisk/bazel (default: auto-detect)
#   VESPER_BAZEL_DISK_CACHE    Optional Bazel --disk_cache directory
#   VESPER_BUILD_CONFIG_JSON   Optional pre-created configuration.json path

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TELEGRAM_DIR="${REPO_ROOT}/Telegram-iOS"
PATCH_DIR="${REPO_ROOT}/Upstream/patches"
BAZELRC="${SCRIPT_DIR}/vesper.bazelrc"
OUT_DIR="${REPO_ROOT}/Artifacts"
LOG_DIR="${REPO_ROOT}/Build/out"

UPSTREAM_COMMIT="4334a025cfdfcbf10ed5d98d5f07914797e7c19f"
UPSTREAM_VERSION="13.5"

PROFILE="${1:-nowebkit}"
DRY_RUN=0
SKIP_PATCHES=0
OVERRIDE_XCODE=0
TEMP_CFG_FILE=""

shift || true
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --skip-patches) SKIP_PATCHES=1 ;;
    --override-xcode) OVERRIDE_XCODE=1 ;;
    *)
      echo "ERROR: Unknown option: $1" >&2
      exit 2
      ;;
  esac
  shift
done

cleanup() {
  if [[ -n "${TEMP_CFG_FILE}" && -f "${TEMP_CFG_FILE}" ]]; then
    rm -f "${TEMP_CFG_FILE}"
  fi
}
trap cleanup EXIT INT TERM

validate_profile() {
  case "$1" in
    baseline|development|nowebkit|release|all) ;;
    *)
      echo "ERROR: Unknown profile '$1'. Expected: baseline | development | nowebkit | release | all" >&2
      exit 2
      ;;
  esac
}

require_macos_toolchain() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "BLOCKED: macOS host required to build Swift/Bazel Telegram-iOS IPA." >&2
    echo "Detected OS: $(uname -s) ($(uname -m))." >&2
    echo "On Linux, use './build.sh all' to build RustCore (aarch64-apple-ios), ObjC/C11 modules, and host tests." >&2
    exit 10
  fi

  for cmd in xcodebuild xcrun git python3 rustc cargo unzip otool nm; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      echo "ERROR: Missing required macOS tool: $cmd" >&2
      exit 11
    fi
  done

  if [[ -n "${VESPER_BAZEL_BIN:-}" ]]; then
    BAZEL_BIN="${VESPER_BAZEL_BIN}"
  elif command -v bazelisk >/dev/null 2>&1; then
    BAZEL_BIN="$(command -v bazelisk)"
  elif command -v bazel >/dev/null 2>&1; then
    BAZEL_BIN="$(command -v bazel)"
  else
    echo "ERROR: Missing Bazel (install bazelisk or set VESPER_BAZEL_BIN)." >&2
    exit 12
  fi
}

check_secrets_hygiene() {
  echo "[1/7] Running secret hygiene scan..."
  python3 "${REPO_ROOT}/Scripts/check_secrets.py" --root "${REPO_ROOT}"
}

check_no_webkit_sources() {
  echo "[2/7] Running static No-WebKit verification on Vesper sources..."
  python3 "${REPO_ROOT}/Scripts/verify_no_webkit.py" --root "${REPO_ROOT}"
}

build_rust_ios() {
  echo "[3/7] Staging VesperRustCore into Telegram-iOS/submodules/VesperRustCore (compiled by Bazel @rules_rust — shared std, zero -Clto)..."
  local stage_dir="${TELEGRAM_DIR}/submodules/VesperRustCore"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "  DRY-RUN: stage RustCore/vesper-*, vesper_ffi.h, VesperCore/Integration/*.swift, and Build/macos/vesper_rustcore.BUILD -> ${stage_dir}"
    return 0
  fi
  rm -rf "${stage_dir}"
  mkdir -p "${stage_dir}/crates" "${stage_dir}/include" "${stage_dir}/Sources"
  for crate in core security cache search storage downloads media filters export indexer network diagnostics ffi; do
    mkdir -p "${stage_dir}/crates/vesper-${crate}"
    cp -R "${REPO_ROOT}/RustCore/vesper-${crate}/src" "${stage_dir}/crates/vesper-${crate}/src"
  done
  cp "${REPO_ROOT}/RustCore/vesper-ffi/include/vesper_ffi.h" "${stage_dir}/include/vesper_ffi.h"
  cp "${REPO_ROOT}/VesperCore/Integration/VesperRustBridge.swift" "${stage_dir}/Sources/VesperRustBridge.swift"
  cp "${REPO_ROOT}/VesperCore/Integration/VesperSettingsScreen.swift" "${stage_dir}/Sources/VesperSettingsScreen.swift"
  cp "${REPO_ROOT}/VesperCore/Integration/VesperMediaCacheScreen.swift" "${stage_dir}/Sources/VesperMediaCacheScreen.swift"
  cp "${REPO_ROOT}/VesperCore/Integration/VesperBackgroundKeepalive.swift" "${stage_dir}/Sources/VesperBackgroundKeepalive.swift"
  cp "${REPO_ROOT}/Build/macos/vesper_rustcore.BUILD" "${stage_dir}/BUILD"
  echo "  Staged VesperRustCore (13 Rust crates + vesper_ffi.h + VesperRustBridge + VesperSettingsScreen + VesperMediaCacheScreen + VesperBackgroundKeepalive)."
}

check_upstream_and_patches() {
  echo "[4/7] Verifying pinned upstream Telegram-iOS (${UPSTREAM_VERSION} @ ${UPSTREAM_COMMIT:0:8}) & patches..."
  if [[ ! -d "${TELEGRAM_DIR}/.git" ]]; then
    echo "ERROR: Missing Telegram-iOS git clone at ${TELEGRAM_DIR}" >&2
    echo "Clone upstream first:" >&2
    echo "  git clone --depth 1 https://github.com/TelegramMessenger/Telegram-iOS.git Telegram-iOS" >&2
    echo "  git -C Telegram-iOS fetch --depth 1 origin ${UPSTREAM_COMMIT}" >&2
    echo "  git -C Telegram-iOS checkout ${UPSTREAM_COMMIT}" >&2
    exit 13
  fi

  local head_sha
  head_sha="$(git -C "${TELEGRAM_DIR}" rev-parse HEAD)"
  echo "  Upstream HEAD: ${head_sha}"
  if [[ "${head_sha}" != "${UPSTREAM_COMMIT}" && "$DRY_RUN" -eq 0 ]]; then
    echo "  WARN: HEAD (${head_sha:0:8}) differs from pinned ${UPSTREAM_COMMIT:0:8}" >&2
  fi

  if [[ "$SKIP_PATCHES" -eq 1 ]]; then
    echo "  SKIP: --skip-patches requested."
    return 0
  fi
  if [[ ! -d "${PATCH_DIR}" ]]; then
    echo "  WARN: No patches directory at ${PATCH_DIR}"
    return 0
  fi
  shopt -s nullglob
  for patch in "${PATCH_DIR}"/*.patch; do
    echo "  Patch: $(basename "$patch")"
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "    DRY-RUN: git -C ${TELEGRAM_DIR} apply --check ${patch}"
    else
      if git -C "${TELEGRAM_DIR}" apply --reverse --check "$patch" >/dev/null 2>&1; then
        echo "    (already applied)"
      else
        git -C "${TELEGRAM_DIR}" apply --check "$patch"
        git -C "${TELEGRAM_DIR}" apply "$patch"
      fi
    fi
  done
  shopt -u nullglob
}

prepare_configuration_json() {
  if [[ -n "${VESPER_BUILD_CONFIG_JSON:-}" && -f "${VESPER_BUILD_CONFIG_JSON}" ]]; then
    echo "${VESPER_BUILD_CONFIG_JSON}"
    return 0
  fi

  local api_id="${VESPER_TELEGRAM_API_ID:-${TELEGRAM_API_ID:-30072531}}"
  local api_hash="${TELEGRAM_API_HASH:-}"
  if [[ -z "${api_hash}" ]]; then
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "/tmp/vesper-configuration.dry-run.json"
      return 0
    fi
    echo "ERROR: TELEGRAM_API_HASH environment variable is not set." >&2
    echo "Set it via GitHub Actions Secrets or your shell environment (never commit it)." >&2
    exit 14
  fi

  local base_dir="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
  TEMP_CFG_FILE="$(mktemp "${base_dir}/vesper-configuration.XXXXXX.json")"
  chmod 600 "${TEMP_CFG_FILE}"
  python3 - "${TEMP_CFG_FILE}" "${api_id}" "${api_hash}" <<'PYEOF'
import json, sys
out_path, api_id, api_hash = sys.argv[1], sys.argv[2], sys.argv[3]
cfg = {
    "api_id": str(api_id),
    "api_hash": api_hash,
    "bundle_id": "org.vesper.messenger",
    "team_id": "",
    "app_display_name": "Vesper",
    "app_version": "0.1.0",
    "is_internal_build": False,
    "is_appstore_build": False,
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(cfg, f, indent=2)
PYEOF
  echo "${TEMP_CFG_FILE}"
}

audit_ipa_dependencies() {
  local ipa_path="$1"
  local report_path="$2"
  local strict_nowebkit="$3"

  echo "[7/7] Running Mach-O direct & transitive WebKit dependency audit on $(basename "${ipa_path}")..."
  local tmp_extract
  tmp_extract="$(mktemp -d)"
  trap 'rm -rf "${tmp_extract}"; cleanup' EXIT INT TERM

  unzip -q "${ipa_path}" -d "${tmp_extract}"

  local forbidden_re="WebKit\.framework|SafariServices\.framework|JavaScriptCore\.framework|BrowserEngineKit\.framework"
  local violations=0
  {
    echo "# Vesper IPA Mach-O Dependency Report"
    echo "# IPA: $(basename "${ipa_path}")"
    echo "# Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "# Strict No-WebKit Gate: ${strict_nowebkit}"
    echo ""
  } > "${report_path}"

  while IFS= read -r -d '' bin; do
    local magic
    magic="$(od -An -tx4 -N4 "${bin}" 2>/dev/null | tr -d ' \n' || true)"
    case "${magic}" in
      feedfacf|cffaedfe|feedface|cefaedfe|cafebabe|bebafeca) ;;
      *) continue ;;
    esac
    local rel="${bin#${tmp_extract}/}"
    local otool_out
    otool_out="$(otool -L "${bin}" 2>&1 || true)"
    local nm_out
    if command -v dyld_info >/dev/null 2>&1; then
      nm_out="$(dyld_info -imports "${bin}" 2>&1 | grep -E "WKWebView|UIWebView|SFSafariViewController|JSContext|ASWebAuthenticationSession|WKWebsiteDataStore|SSReadingList|BEWebContentProcess" || true)"
    else
      nm_out="$(nm -u -j "${bin}" 2>&1 | grep -E "WKWebView|UIWebView|SFSafariViewController|JSContext|ASWebAuthenticationSession|WKWebsiteDataStore|SSReadingList|BEWebContentProcess" || true)"
    fi
    {
      echo "## ${rel}"
      echo "\`\`\`"
      echo "${otool_out}"
      echo "\`\`\`"
      if [[ -n "${nm_out}" ]]; then
        echo "Forbidden undefined symbols:"
        echo "\`\`\`"
        echo "${nm_out}"
        echo "\`\`\`"
      fi
      echo ""
    } >> "${report_path}"

    if echo "${otool_out}" | grep -qE "${forbidden_re}" || [[ -n "${nm_out}" ]]; then
      violations=$((violations + 1))
      echo "  [WARN/VIOLATION] Forbidden WebKit/SafariServices/JSC ref in ${rel}" >&2
    fi
  done < <(find "${tmp_extract}/Payload" -type f -print0)

  rm -rf "${tmp_extract}"
  trap cleanup EXIT INT TERM

  {
    echo "---"
    echo "TOTAL_FORBIDDEN_MACH_O_VIOLATIONS=${violations}"
  } >> "${report_path}"

  if [[ "${strict_nowebkit}" == "1" && "${violations}" -gt 0 ]]; then
    echo "FAIL: ${violations} Mach-O binary(ies) reference forbidden WebKit/SafariServices/JSC frameworks." >&2
    echo "See ${report_path} for full otool -L & nm -u output." >&2
    exit 16
  fi
  echo "  Dependency audit complete: ${violations} violation(s) -> ${report_path}"
}

build_profile() {
  local prof="$1"
  local bazel_cfg=""
  local ipa_name=""
  local strict_nowebkit="0"

  case "$prof" in
    baseline)    bazel_cfg="vesper_baseline"; ipa_name="Vesper-Baseline.ipa"; strict_nowebkit="0" ;;
    development) bazel_cfg="vesper_dev";      ipa_name="Vesper-Development.ipa"; strict_nowebkit="1" ;;
    nowebkit)    bazel_cfg="vesper_nowebkit"; ipa_name="Vesper-NoWebKit.ipa"; strict_nowebkit="1" ;;
    release)     bazel_cfg="vesper_release";  ipa_name="Vesper-Release.ipa"; strict_nowebkit="1" ;;
  esac

  echo "[5/7] Preparing ephemeral configuration repository & JSON for '${prof}' (never logged)..."
  local cfg_json
  cfg_json="$(prepare_configuration_json)"

  local api_id="${VESPER_TELEGRAM_API_ID:-${TELEGRAM_API_ID:-30072531}}"
  if [[ "$DRY_RUN" -eq 0 ]]; then
    local cfg_repo="${TELEGRAM_DIR}/build-input/configuration-repository"
    rm -rf "${cfg_repo}"
    mkdir -p "${cfg_repo}/provisioning"
    : > "${cfg_repo}/WORKSPACE"
    printf 'module(\n    name = "build_configuration",\n)\n' > "${cfg_repo}/MODULE.bazel"
    : > "${cfg_repo}/BUILD"

    # Import upstream fake-codesigning certificates & refresh profile ExpirationDate to 2030
    (
      cd "${TELEGRAM_DIR}"
      python3 build-system/Make/ImportCertificates.py --path build-system/fake-codesigning/certs
    )
    security set-key-partition-list -S apple-tool:,apple: -k secret temp.keychain >/dev/null 2>&1 || true
    python3 - "${TELEGRAM_DIR}/build-system/fake-codesigning/profiles" "${cfg_repo}/provisioning" <<'PYEOF'
import datetime, os, plistlib, subprocess, sys, tempfile

src_dir, dst_dir = sys.argv[1], sys.argv[2]
identity = "Apple Distribution: Telegram FZ-LLC (C67CF9S4VU)"
files = sorted(f for f in os.listdir(src_dir) if f.endswith(".mobileprovision"))

for name in files:
    src = os.path.join(src_dir, name)
    dst = os.path.join(dst_dir, name)
    raw = subprocess.check_output(["security", "cms", "-D", "-i", src])
    pl = plistlib.loads(raw)
    pl["ExpirationDate"] = datetime.datetime(2030, 10, 1, 0, 0, 0)
    pl.pop("DER-Encoded-Profile", None)
    with tempfile.NamedTemporaryFile(suffix=".plist", delete=False) as tf:
        plistlib.dump(pl, tf, fmt=plistlib.FMT_XML)
        tmp_plist = tf.name
    try:
        subprocess.check_call([
            "security", "cms", "-S",
            "-k", "temp.keychain",
            "-N", identity,
            "-i", tmp_plist,
            "-o", dst,
        ])
    finally:
        os.unlink(tmp_plist)

with open(os.path.join(dst_dir, "BUILD"), "w", encoding="utf-8") as f:
    f.write("exports_files([\n")
    for name in files:
        f.write(f'    "{name}",\n')
    f.write("])\n")
print(f"    Refreshed {len(files)} fake-codesigning provisioning profiles (ExpirationDate=2030-10-01).")
PYEOF

    python3 - "${cfg_json}" "${cfg_repo}/variables.bzl" "${BAZEL_BIN:-bazelisk}" <<'PYEOF'
import json, sys
cfg_path, vars_path, bazel_path = sys.argv[1], sys.argv[2], sys.argv[3]
with open(cfg_path, "r", encoding="utf-8") as f:
    cfg = json.load(f)
lines = [
    f'telegram_bazel_path = "{bazel_path}"',
    'telegram_use_xcode_managed_codesigning = False',
    'telegram_bundle_id = "ph.telegra.Telegraph"',
    f'telegram_api_id = "{cfg.get("api_id", "30072531")}"',
    f'telegram_api_hash = "{cfg.get("api_hash", "")}"',
    'telegram_team_id = "C67CF9S4VU"',
    'telegram_is_internal_build = "false"',
    'telegram_is_appstore_build = "false"',
    'telegram_appstore_id = "686449807"',
    'telegram_app_specific_url_scheme = "vesper"',
    'telegram_premium_iap_product_id = "org.telegram.telegramPremium.monthly"',
    'telegram_aps_environment = "production"',
    'telegram_enable_siri = False',
    'telegram_enable_icloud = False',
    'telegram_enable_watch = False',
    'telegram_has_widget_runtime_extension = False',
]
with open(vars_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")
PYEOF
    chmod 600 "${cfg_repo}/variables.bzl"
  fi

  echo "[6/7] Building profile '${prof}' -> ${ipa_name} (bazel config: ${bazel_cfg})..."
  local build_cmd=(
    "${BAZEL_BIN:-bazelisk}"
    --bazelrc="${BAZELRC}"
    build
    "--config=${bazel_cfg}"
    "--//Telegram:disableExtensions=true"
    "--define=buildNumber=${VESPER_BUILD_NUMBER:-10007}"
    "--define=VESPER_TELEGRAM_API_ID=${api_id}"
    "--define=VESPER_CONFIG_JSON=${cfg_json}"
  )
  if [[ -n "${VESPER_BAZEL_DISK_CACHE:-}" ]]; then
    build_cmd+=("--disk_cache=${VESPER_BAZEL_DISK_CACHE}")
  fi
  build_cmd+=("//Telegram:Telegram")

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "  DRY-RUN: (cd ${TELEGRAM_DIR} && ${build_cmd[*]})"
    echo "  DRY-RUN: Output target -> ${OUT_DIR}/${ipa_name}"
    echo "  DRY-RUN: Dependency report -> ${OUT_DIR}/dependency-report-${prof}.txt (strict_nowebkit=${strict_nowebkit})"
    return 0
  fi

  mkdir -p "${LOG_DIR}" "${OUT_DIR}"
  (
    cd "${TELEGRAM_DIR}"
    "${build_cmd[@]}"
  ) 2>&1 | tee "${LOG_DIR}/bazel-${prof}.log"

  local built_ipa="${TELEGRAM_DIR}/bazel-bin/Telegram/Telegram.ipa"
  if [[ ! -f "${built_ipa}" ]]; then
    echo "ERROR: Expected IPA not found at ${built_ipa}" >&2
    exit 15
  fi

  cp "${built_ipa}" "${OUT_DIR}/${ipa_name}"
  (cd "${OUT_DIR}" && shasum -a 256 "${ipa_name}") >> "${OUT_DIR}/SHA256SUMS.txt"

  audit_ipa_dependencies "${OUT_DIR}/${ipa_name}" "${OUT_DIR}/dependency-report-${prof}.txt" "${strict_nowebkit}"
  echo "SUCCESS: Built ${OUT_DIR}/${ipa_name}"
}

validate_profile "$PROFILE"

if [[ "$DRY_RUN" -eq 0 ]]; then
  require_macos_toolchain
fi

check_secrets_hygiene
check_no_webkit_sources
build_rust_ios
check_upstream_and_patches

if [[ "$PROFILE" == "all" ]]; then
  build_profile baseline
  build_profile nowebkit
  build_profile release
else
  build_profile "$PROFILE"
fi
