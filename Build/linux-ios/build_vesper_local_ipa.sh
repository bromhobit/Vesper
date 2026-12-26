#!/usr/bin/env bash
# Vesper — 100% Local Linux -> iPhone (arm64-apple-ios15.0) Vesper-NoWebKit.ipa Builder
#
# Assembles the REAL native Swift 5.8 + UIKit + Official TDLib + RustCore +
# WebKitShield + FirefoxD + SecurityCenter Telegram client into Vesper-NoWebKit.ipa
# directly on Linux x86_64 — ZERO macOS, ZERO Xcode, ZERO GitHub Actions, ZERO WebKit!
#
# Usage:
#   ./Build/linux-ios/build_vesper_local_ipa.sh [--skip-rust] [--skip-objc] [--no-copy-downloads]

set -euo pipefail
umask 022

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

SWIFT_HOME="${VESPER_SWIFT58_HOME:-/home/deck/.local/share/swift-5.8-ios}"
COMPAT_LIBS="/home/deck/.local/share/swift-toolchain/compat-libs"
export LD_LIBRARY_PATH="${COMPAT_LIBS}:${SWIFT_HOME}/linux/iphone/lib/swift/linux:${SWIFT_HOME}/linux/host/lib/swift/linux${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"

SWIFTC="${SWIFT_HOME}/linux/iphone/bin/swiftc"
CLANG="${SWIFT_HOME}/linux/iphone/bin/clang"
RSRC="${SWIFT_HOME}/linux/iphone/lib/swift"
SDK="${VESPER_IOS_SDK:-/home/deck/theos/sdks/iPhoneOS16.5.sdk}"
LDID="${VESPER_LDID:-/home/deck/theos/toolchain/linux/iphone/bin/ldid}"
OTOOL="/home/deck/theos/toolchain/linux/iphone/bin/otool"
RT_LIB="/home/deck/.gemini/antigravity/scratch/NEON-Browser/Build/toolchain/libclang_rt.ios.a"

TDLIB_DIST="${REPO_ROOT}/Build/tdlib-ios/dist"
TDLIB_LIB="${TDLIB_DIST}/lib"
TDLIB_INC="${TDLIB_DIST}/include"

WORK="${REPO_ROOT}/Build/out/linux-ipa"
MOD_DIR="${WORK}/modules"
MC_DIR="${WORK}/module-cache"
APP_BUNDLE="${WORK}/Payload/Vesper.app"
IPA_OUT="${REPO_ROOT}/Artifacts/Vesper-NoWebKit.ipa"
DOWNLOADS_DST="/home/deck/Загрузки/Vesper-NoWebKit.ipa"

SKIP_RUST=0
SKIP_OBJC=0
COPY_DOWNLOADS=1

for arg in "$@"; do
  case "$arg" in
    --skip-rust) SKIP_RUST=1 ;;
    --skip-objc) SKIP_OBJC=1 ;;
    --no-copy-downloads) COPY_DOWNLOADS=0 ;;
    *)
      echo "ERROR: Unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

for req in "${SWIFTC}" "${CLANG}" "${SDK}" "${LDID}" "${RT_LIB}"; do
  if [[ ! -e "${req}" ]]; then
    echo "ERROR: Missing required toolchain component: ${req}" >&2
    exit 1
  fi
done

if [[ ! -f "${TDLIB_LIB}/libtdjson_static.a" ]]; then
  echo "ERROR: Missing TDLib iOS archive at ${TDLIB_LIB}/libtdjson_static.a" >&2
  exit 1
fi

if [[ "${SKIP_RUST}" -eq 0 && ! -f "${REPO_ROOT}/Artifacts/libs/libvesper_ffi.a" ]]; then
  "${REPO_ROOT}/build.sh" rust-ios
fi
if [[ "${SKIP_OBJC}" -eq 0 && ! -f "${REPO_ROOT}/Artifacts/libs/libvesper_objc_ios.a" ]]; then
  "${REPO_ROOT}/build.sh" objc-ios
fi

rm -rf "${WORK}"
mkdir -p "${MOD_DIR}" "${MC_DIR}" "${APP_BUNDLE}" "${REPO_ROOT}/Artifacts"

SWIFT_COMMON=(
  -target arm64-apple-ios15.0
  -sdk "${SDK}"
  -resource-dir "${RSRC}"
  -Xfrontend -module-cache-path -Xfrontend "${MC_DIR}"
  -parse-as-library
  -whole-module-optimization
  -O
  -DVESPER_CLIENT
  -DVESPER_NO_WEBKIT
  -DVESPER_ENABLE_RUST_CORE
  -DVESPER_DISABLE_TELEMETRY
)

echo "==> [1/6] Compiling Vesper Swift modules (arm64-apple-ios15.0)..."

echo "    SwiftBridge"
"${SWIFTC}" "${SWIFT_COMMON[@]}" \
  -module-name SwiftBridge \
  -I "${REPO_ROOT}/SwiftBridge" \
  -I "${REPO_ROOT}/RustCore/vesper-ffi/include" \
  -emit-module -emit-module-path "${MOD_DIR}/SwiftBridge.swiftmodule" \
  -emit-object -o "${MOD_DIR}/SwiftBridge.o" \
  "${REPO_ROOT}/SwiftBridge/VesperFFIBridge.swift"

echo "    VesperCustomization"
"${SWIFTC}" "${SWIFT_COMMON[@]}" \
  -module-name VesperCustomization \
  -emit-module -emit-module-path "${MOD_DIR}/VesperCustomization.swiftmodule" \
  -emit-object -o "${MOD_DIR}/VesperCustomization.o" \
  "${REPO_ROOT}"/Extensions/Customization/*.swift

echo "    VesperCore"
"${SWIFTC}" "${SWIFT_COMMON[@]}" \
  -module-name VesperCore \
  -I "${MOD_DIR}" \
  -emit-module -emit-module-path "${MOD_DIR}/VesperCore.swiftmodule" \
  -emit-object -o "${MOD_DIR}/VesperCore.o" \
  "${REPO_ROOT}"/VesperCore/*.swift

# Compile optional extension Swift modules only when present & clean
EXT_OBJS=()
for pair in \
  "VesperDesignAndThemes:Extensions/DesignSystem,Extensions/Themes" \
  "VesperMedia:Extensions/Media,Extensions/MediaTools" \
  "VesperLocalization:Extensions/Localization" \
  "VesperDownloadManager:Extensions/DownloadManager" \
  "VesperMessageTools:Extensions/MessageTools" \
  "VesperSearchEngine:Extensions/SearchEngine" \
  "VesperPerformance:Extensions/Performance"; do
  mname="${pair%%:*}"
  dirs="${pair#*:}"
  mfiles=()
  IFS=',' read -r -a darr <<< "${dirs}"
  for d in "${darr[@]}"; do
    while IFS= read -r f; do mfiles+=("$f"); done < <(find "${REPO_ROOT}/${d}" -maxdepth 1 -name '*.swift' | sort)
  done
  if [[ ${#mfiles[@]} -gt 0 ]]; then
    echo "    ${mname}"
    "${SWIFTC}" "${SWIFT_COMMON[@]}" \
      -module-name "${mname}" \
      -I "${MOD_DIR}" \
      -I "${REPO_ROOT}/SwiftBridge" \
      -I "${REPO_ROOT}/RustCore/vesper-ffi/include" \
      -emit-module -emit-module-path "${MOD_DIR}/${mname}.swiftmodule" \
      -emit-object -o "${MOD_DIR}/${mname}.o" \
      "${mfiles[@]}"
    EXT_OBJS+=("${MOD_DIR}/${mname}.o")
  fi
done

echo "==> [2/6] Compiling Vesper App/ (UIKit + TDLib JSON Client)..."
APP_SWIFT_FILES=()
while IFS= read -r f; do APP_SWIFT_FILES+=("$f"); done < <(find "${REPO_ROOT}/App" -name '*.swift' | sort)
if [[ ${#APP_SWIFT_FILES[@]} -eq 0 ]]; then
  echo "ERROR: No Swift files found in ${REPO_ROOT}/App" >&2
  exit 1
fi

APP_SWIFT_COMMON=(
  -target arm64-apple-ios15.0
  -sdk "${SDK}"
  -resource-dir "${RSRC}"
  -Xfrontend -module-cache-path -Xfrontend "${MC_DIR}"
  -whole-module-optimization
  -O
  -DVESPER_CLIENT
  -DVESPER_NO_WEBKIT
  -DVESPER_ENABLE_RUST_CORE
  -DVESPER_DISABLE_TELEMETRY
)

"${SWIFTC}" "${APP_SWIFT_COMMON[@]}" \
  -module-name Vesper \
  -I "${MOD_DIR}" \
  -I "${REPO_ROOT}/SwiftBridge" \
  -I "${REPO_ROOT}/RustCore/vesper-ffi/include" \
  -I "${REPO_ROOT}/WebKitShield" \
  -I "${REPO_ROOT}/FirefoxD" \
  -I "${REPO_ROOT}/Extensions/SecurityCenter" \
  -I "${TDLIB_INC}" \
  -Xcc -DTDJSON_STATIC_DEFINE \
  -import-objc-header "${REPO_ROOT}/App/Bridging/VesperAppBridging.h" \
  -emit-object -o "${MOD_DIR}/VesperApp.o" \
  "${APP_SWIFT_FILES[@]}"

echo "==> [3/6] Linking Payload/Vesper.app/Vesper with ld64.lld..."
TD_ARCHIVES=()
for a in \
  libtdjson_static.a \
  libtdjson_private.a \
  libtdclient.a \
  libtdcore.a \
  libtdmtproto.a \
  libtdapi.a \
  libtdnet.a \
  libtddb.a \
  libtdsqlite.a \
  libtdactor.a \
  libtde2e.a \
  libtdutils.a \
  libssl.a \
  libcrypto.a; do
  if [[ -f "${TDLIB_LIB}/${a}" ]]; then
    TD_ARCHIVES+=("${TDLIB_LIB}/${a}")
  fi
done

if [[ ${#TD_ARCHIVES[@]} -eq 0 ]]; then
  echo "ERROR: No TDLib/OpenSSL archives found in ${TDLIB_LIB}" >&2
  exit 1
fi

"${CLANG}" \
  -target arm64-apple-ios15.0 \
  -isysroot "${SDK}" \
  -fuse-ld=lld \
  -O2 \
  -L"${SDK}/usr/lib/swift" \
  -L"${RSRC}/iphoneos" \
  -Wl,-dead_strip \
  -Wl,-rpath,/usr/lib/swift \
  -Wl,-rpath,@executable_path/Frameworks \
  "${MOD_DIR}/VesperApp.o" \
  "${MOD_DIR}/VesperCore.o" \
  "${MOD_DIR}/VesperCustomization.o" \
  "${MOD_DIR}/SwiftBridge.o" \
  "${EXT_OBJS[@]}" \
  "${REPO_ROOT}/Artifacts/libs/libvesper_ffi.a" \
  "${REPO_ROOT}/Artifacts/libs/libvesper_objc_ios.a" \
  "${REPO_ROOT}/Artifacts/libs/libvesper_design_media_arm64.a" \
  "${REPO_ROOT}/Artifacts/libs/libvesper_perf_policy_arm64.a" \
  "${TD_ARCHIVES[@]}" \
  "${RT_LIB}" \
  -framework UIKit \
  -framework Foundation \
  -framework CoreGraphics \
  -framework QuartzCore \
  -framework CoreImage \
  -framework Security \
  -framework LocalAuthentication \
  -framework AVFoundation \
  -framework AVKit \
  -framework AudioToolbox \
  -framework CoreMedia \
  -framework SystemConfiguration \
  -framework CFNetwork \
  -framework CoreFoundation \
  -lz \
  -lc++ \
  -lresolv \
  -o "${APP_BUNDLE}/Vesper"

echo "==> [4/6] Assembling Vesper.app bundle (Info.plist, RGB PNG icons, RU/EN strings)..."
cp "${SCRIPT_DIR}/Info-Vesper.plist" "${APP_BUNDLE}/Info.plist"
# Inject private TELEGRAM_API_HASH strictly into staged Info.plist (never tracked files, never echoed)
python3 - "${REPO_ROOT}/Config/Secrets.local.xcconfig" "${APP_BUNDLE}/Info.plist" <<'PY'
import os, plistlib, sys
cfg_path, plist_path = sys.argv[1], sys.argv[2]
api_hash = os.environ.get("TELEGRAM_API_HASH", "").strip()
if (not api_hash or "$(" in api_hash) and os.path.isfile(cfg_path):
    with open(cfg_path, "r", encoding="utf-8", errors="ignore") as f:
        for line in f:
            s = line.strip()
            if s.startswith("VESPER_TELEGRAM_API_HASH"):
                _, _, val = s.partition("=")
                val = val.strip().strip('"').strip("'")
                if val and "$(" not in val and "REPLACE_WITH" not in val:
                    api_hash = val
                    break
if api_hash:
    with open(plist_path, "rb") as f:
        pl = plistlib.load(f)
    pl["VesperTelegramAPIHash"] = api_hash
    with open(plist_path, "wb") as f:
        plistlib.dump(pl, f)
    print("    Injected local Telegram API credentials into staged Info.plist (value redacted).")
PY
printf 'APPL????' > "${APP_BUNDLE}/PkgInfo"

# Copy primary RGB PNG icons with exact CFBundleIconFiles names
ICON_SRC="${REPO_ROOT}/Resources/Assets.xcassets/AppIcon.appiconset"
cp "${ICON_SRC}/AppIcon-iphone-60x60@2x.png" "${APP_BUNDLE}/AppIcon60x60@2x.png"
cp "${ICON_SRC}/AppIcon-iphone-60x60@3x.png" "${APP_BUNDLE}/AppIcon60x60@3x.png"
cp "${ICON_SRC}/AppIcon-iphone-40x40@2x.png" "${APP_BUNDLE}/AppIcon40x40@2x.png"
cp "${ICON_SRC}/AppIcon-iphone-40x40@3x.png" "${APP_BUNDLE}/AppIcon40x40@3x.png"
cp "${ICON_SRC}/AppIcon-iphone-29x29@2x.png" "${APP_BUNDLE}/AppIcon29x29@2x.png"
cp "${ICON_SRC}/AppIcon-iphone-29x29@3x.png" "${APP_BUNDLE}/AppIcon29x29@3x.png"
cp "${ICON_SRC}/AppIcon-iphone-20x20@2x.png" "${APP_BUNDLE}/AppIcon20x20@2x.png"
cp "${ICON_SRC}/AppIcon-iphone-20x20@3x.png" "${APP_BUNDLE}/AppIcon20x20@3x.png"

# Copy alternate RGB PNG icons
for alt in VesperAMOLED VesperDark VesperMinimal; do
  if [[ -f "${REPO_ROOT}/Resources/AlternateIcons/${alt}@2x.png" ]]; then
    cp "${REPO_ROOT}/Resources/AlternateIcons/${alt}@2x.png" "${APP_BUNDLE}/"
  fi
  if [[ -f "${REPO_ROOT}/Resources/AlternateIcons/${alt}@3x.png" ]]; then
    cp "${REPO_ROOT}/Resources/AlternateIcons/${alt}@3x.png" "${APP_BUNDLE}/"
  fi
done

# Copy RU/EN localizations
for lang in ru en; do
  mkdir -p "${APP_BUNDLE}/${lang}.lproj"
  if [[ -f "${REPO_ROOT}/Resources/${lang}.lproj/Vesper.strings" ]]; then
    cp "${REPO_ROOT}/Resources/${lang}.lproj/Vesper.strings" "${APP_BUNDLE}/${lang}.lproj/Vesper.strings"
  fi
  if [[ -f "${REPO_ROOT}/Extensions/Localization/${lang}.lproj/Localizable.strings" ]]; then
    cp "${REPO_ROOT}/Extensions/Localization/${lang}.lproj/Localizable.strings" "${APP_BUNDLE}/${lang}.lproj/Localizable.strings"
  fi
done

echo "==> [5/6] Signing with ldid & packaging Vesper-NoWebKit.ipa..."
chmod -R a+rX "${APP_BUNDLE}"
chmod 755 "${APP_BUNDLE}/Vesper"
"${LDID}" -Iorg.vesper.messenger -S"${SCRIPT_DIR}/entitlements.plist" "${APP_BUNDLE}/Vesper"

rm -f "${IPA_OUT}"
(cd "${WORK}" && zip -qr -9 "${IPA_OUT}" Payload)

echo "==> [6/6] Strict Mach-O No-WebKit / Zero-Jailbreak binary audit..."
DEP_REPORT="${REPO_ROOT}/Artifacts/dependency-report-linux-nowebkit.txt"
OTOOL_OUT="$("${OTOOL}" -L "${APP_BUNDLE}/Vesper" 2>&1)"
NM_FORBIDDEN="$(llvm-nm -u "${APP_BUNDLE}/Vesper" 2>&1 | grep -E "WKWebView|UIWebView|SFSafariViewController|JSContext|ASWebAuthenticationSession|WKWebsiteDataStore|SSReadingList|ellekit|substrate|roothide|jbroot" || true)"
{
  echo "# Vesper-NoWebKit.ipa (Linux Swift 5.8 + TDLib + RustCore) Dependency Report"
  echo "# Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "# Binary: Payload/Vesper.app/Vesper"
  echo "# Size: $(stat -c%s "${APP_BUNDLE}/Vesper") bytes"
  echo "# IPA Size: $(stat -c%s "${IPA_OUT}") bytes"
  echo ""
  echo "## otool -L"
  echo "\`\`\`"
  echo "${OTOOL_OUT}"
  echo "\`\`\`"
  echo ""
  echo "## Forbidden symbols check"
  if [[ -n "${NM_FORBIDDEN}" ]]; then
    echo "${NM_FORBIDDEN}"
  else
    echo "NONE (0 forbidden symbols)"
  fi
} > "${DEP_REPORT}"

if echo "${OTOOL_OUT}" | grep -qE "WebKit\.framework|SafariServices\.framework|JavaScriptCore\.framework|BrowserEngineKit\.framework|ellekit|substrate|roothide"; then
  echo "FAIL: Forbidden framework linkage detected in Payload/Vesper.app/Vesper!" >&2
  cat "${DEP_REPORT}" >&2
  exit 16
fi
if [[ -n "${NM_FORBIDDEN}" ]]; then
  echo "FAIL: Forbidden undefined symbol detected in Payload/Vesper.app/Vesper!" >&2
  echo "${NM_FORBIDDEN}" >&2
  exit 17
fi

python3 "${REPO_ROOT}/Scripts/verify_no_webkit.py" --root "${REPO_ROOT}" --ipa "${IPA_OUT}" --strict-binary

(cd "${REPO_ROOT}/Artifacts" && {
  find libs -maxdepth 2 -type f | sort
  echo "Vesper-NoWebKit.ipa"
} | while read -r rel; do sha256sum "${rel}"; done > SHA256SUMS.txt)

if [[ "${COPY_DOWNLOADS}" -eq 1 && -d "/home/deck/Загрузки" ]]; then
  cp "${IPA_OUT}" "${DOWNLOADS_DST}"
  echo "    Copied to ${DOWNLOADS_DST} ($(du -h "${DOWNLOADS_DST}" | cut -f1))"
fi

echo "SUCCESS: Built & verified ${IPA_OUT} ($(du -h "${IPA_OUT}" | cut -f1))"
echo "         Dependency report: ${DEP_REPORT}"
