#!/usr/bin/env bash
# Vesper — Unified Build & Verification Entrypoint
#
# Subcommands:
#   rust-host   Build RustCore workspace on host (release) + libvesper_ffi.a
#   rust-ios    Cross-compile vesper-ffi for aarch64-apple-ios -> Artifacts/libs/libvesper_ffi.a
#   objc-ios    Compile FirefoxD & WebKitShield ObjC modules for arm64-apple-ios15.0 (-Werror)
#   host-test   Run cargo test --workspace + SwiftBridge C smoke test + FirefoxD/Shield host tests
#   verify      Run secret scan, No-WebKit source/binary audit, and SHA256SUMS generation
#   checksums   Regenerate Artifacts/SHA256SUMS.txt
#   all         Run rust-host, rust-ios, objc-ios, host-test, verify (in order)
#
# Note: Full Swift/Bazel Telegram-iOS .ipa builds require macOS + Xcode + Bazel.
# Use ./Build/macos/build_vesper_macos.sh on macOS.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IOS_SDK="${VESPER_IOS_SDK:-/home/deck/theos/sdks/iPhoneOS16.5.sdk}"
IOS_TARGET="arm64-apple-ios15.0"
RUST_MANIFEST="${REPO_ROOT}/RustCore/Cargo.toml"
OBJC_OUT="${REPO_ROOT}/Build/out/objc-ios"
HOST_OUT="${REPO_ROOT}/Build/out/host"
ART_LIBS="${REPO_ROOT}/Artifacts/libs"
SUMS_FILE="${REPO_ROOT}/Artifacts/SHA256SUMS.txt"

usage() {
  echo "Usage: ./build.sh [rust-host|rust-ios|objc-ios|host-test|verify|checksums|all]"
  exit 2
}

cmd_rust_host() {
  echo "==> [rust-host] Building RustCore workspace (release)..."
  cargo build --manifest-path "${RUST_MANIFEST}" --workspace --release
  mkdir -p "${HOST_OUT}"
  if [[ -f "${REPO_ROOT}/RustCore/target/release/libvesper_ffi.a" ]]; then
    cp "${REPO_ROOT}/RustCore/target/release/libvesper_ffi.a" "${HOST_OUT}/libvesper_ffi_host.a"
    echo "    Built ${HOST_OUT}/libvesper_ffi_host.a"
  fi
}

cmd_rust_ios() {
  echo "==> [rust-ios] Cross-compiling vesper-ffi staticlib for aarch64-apple-ios (-Z build-std=std,panic_abort)..."
  if ! rustup target list --installed 2>/dev/null | grep -q '^aarch64-apple-ios$'; then
    echo "ERROR: Rust target 'aarch64-apple-ios' is not installed." >&2
    exit 1
  fi
  cargo rustc \
    --manifest-path "${RUST_MANIFEST}" \
    -p vesper-ffi \
    --release \
    --offline \
    -Z build-std=std,panic_abort \
    --target aarch64-apple-ios \
    --crate-type staticlib
  mkdir -p "${ART_LIBS}"
  local src="${REPO_ROOT}/RustCore/target/aarch64-apple-ios/release/libvesper_ffi.a"
  if [[ ! -f "${src}" ]]; then
    echo "ERROR: Expected static library not found at ${src}" >&2
    exit 1
  fi
  cp "${src}" "${ART_LIBS}/libvesper_ffi.a"
  cp "${REPO_ROOT}/RustCore/vesper-ffi/include/vesper_ffi.h" "${ART_LIBS}/vesper_ffi.h"
  echo "    Staged ${ART_LIBS}/libvesper_ffi.a ($(du -h "${ART_LIBS}/libvesper_ffi.a" | cut -f1))"
}

cmd_objc_ios() {
  echo "==> [objc-ios] Compiling FirefoxD & WebKitShield for ${IOS_TARGET} (-Werror)..."
  if [[ ! -d "${IOS_SDK}" ]]; then
    echo "ERROR: iPhoneOS SDK not found at ${IOS_SDK} (set VESPER_IOS_SDK)" >&2
    exit 1
  fi

  local srcs=(
    "${REPO_ROOT}/WebKitShield/VesperWebKitShieldBridge.m"
    "${REPO_ROOT}/FirefoxD/VesperFirefoxDLauncher.m"
    "${REPO_ROOT}/Extensions/SecurityCenter/VesperSecurityCenter.m"
  )
  local objs=()
  mkdir -p "${OBJC_OUT}" "${ART_LIBS}"

  for src in "${srcs[@]}"; do
    if [[ ! -f "${src}" ]]; then
      echo "ERROR: Missing ObjC source: ${src}" >&2
      exit 1
    fi
    local base
    base="$(basename "${src}" .m)"
    local obj="${OBJC_OUT}/${base}.o"
    echo "    clang ${base}.m -> ${base}.o"
    clang \
      -target "${IOS_TARGET}" \
      -isysroot "${IOS_SDK}" \
      -fobjc-arc \
      -fblocks \
      -O2 \
      -Wall -Wextra -Werror \
      -Wno-unused-parameter \
      -DVESPER_NO_WEBKIT=1 \
      -DVESPER_DISABLE_TELEMETRY=1 \
      -I"${REPO_ROOT}/RustCore/vesper-ffi/include" \
      -I"${REPO_ROOT}/WebKitShield" \
      -I"${REPO_ROOT}/FirefoxD" \
      -I"${REPO_ROOT}/Extensions/SecurityCenter" \
      -c "${src}" \
      -o "${obj}"
    objs+=("${obj}")
  done

  local ar_bin="ar"
  if command -v llvm-ar >/dev/null 2>&1; then
    ar_bin="llvm-ar"
  fi
  local archive="${ART_LIBS}/libvesper_objc_ios.a"
  rm -f "${archive}"
  "${ar_bin}" rcs "${archive}" "${objs[@]}"

  # Stage individual object files & public headers
  cp "${OBJC_OUT}"/Vesper*.o "${ART_LIBS}/"
  cp "${REPO_ROOT}/WebKitShield/VesperWebKitShieldBridge.h" "${ART_LIBS}/"
  cp "${REPO_ROOT}/FirefoxD/VesperFirefoxDLauncher.h" "${ART_LIBS}/"
  cp "${REPO_ROOT}/Extensions/SecurityCenter/VesperSecurityCenter.h" "${ART_LIBS}/"

  echo "    Built ${archive} ($(du -h "${archive}" | cut -f1))"

  # Also build C11 DesignSystem + Media Policy iOS archive if present
  local dt_c="${REPO_ROOT}/Extensions/DesignSystem/vesper_design_tokens_c.c"
  local mp_c="${REPO_ROOT}/Extensions/Media/vesper_media_policy_c.c"
  if [[ -f "${dt_c}" && -f "${mp_c}" ]]; then
    echo "    clang DesignSystem & Media C11 core -> libvesper_design_media_arm64.a"
    clang -target "${IOS_TARGET}" -isysroot "${IOS_SDK}" -std=c11 -O2 -Wall -Wextra -Werror \
      -I"${REPO_ROOT}/Extensions/DesignSystem" -I"${REPO_ROOT}/Extensions/Media" \
      -c "${dt_c}" -o "${OBJC_OUT}/vesper_design_tokens_c.o"
    clang -target "${IOS_TARGET}" -isysroot "${IOS_SDK}" -std=c11 -O2 -Wall -Wextra -Werror \
      -I"${REPO_ROOT}/Extensions/DesignSystem" -I"${REPO_ROOT}/Extensions/Media" \
      -c "${mp_c}" -o "${OBJC_OUT}/vesper_media_policy_c.o"
    local dm_archive="${ART_LIBS}/libvesper_design_media_arm64.a"
    rm -f "${dm_archive}"
    "${ar_bin}" rcs "${dm_archive}" \
      "${OBJC_OUT}/vesper_design_tokens_c.o" \
      "${OBJC_OUT}/vesper_media_policy_c.o"
    cp "${REPO_ROOT}/Extensions/DesignSystem/vesper_design_tokens_c.h" "${ART_LIBS}/"
    cp "${REPO_ROOT}/Extensions/Media/vesper_media_policy_c.h" "${ART_LIBS}/"
    echo "    Built ${dm_archive} ($(du -h "${dm_archive}" | cut -f1))"
  fi
  local perf_c="${REPO_ROOT}/Extensions/Performance/Core/vesper_perf_policy.c"
  if [[ -f "${perf_c}" ]]; then
    echo "    clang Performance C11 core -> libvesper_perf_policy_arm64.a"
    clang -target "${IOS_TARGET}" -isysroot "${IOS_SDK}" -std=c11 -O2 -Wall -Wextra -Werror \
      -I"${REPO_ROOT}/RustCore/vesper-ffi/include" \
      -I"${REPO_ROOT}/Extensions/Performance/Core" \
      -c "${perf_c}" -o "${OBJC_OUT}/vesper_perf_policy.o"
    local perf_archive="${ART_LIBS}/libvesper_perf_policy_arm64.a"
    rm -f "${perf_archive}"
    "${ar_bin}" rcs "${perf_archive}" "${OBJC_OUT}/vesper_perf_policy.o"
    cp "${REPO_ROOT}/Extensions/Performance/Core/vesper_perf_policy.h" "${ART_LIBS}/"
    echo "    Built ${perf_archive} ($(du -h "${perf_archive}" | cut -f1))"
  fi
}

cmd_host_test() {
  echo "==> [host-test] Running RustCore workspace unit & integration tests..."
  cargo test --manifest-path "${RUST_MANIFEST}" --workspace

  local smoke_c="${REPO_ROOT}/SwiftBridge/Tests/ffi_c_smoke.c"
  local host_lib="${REPO_ROOT}/RustCore/target/release/libvesper_ffi.a"
  if [[ -f "${smoke_c}" && -f "${host_lib}" ]]; then
    echo "==> [host-test] Compiling & running SwiftBridge C ABI smoke test..."
    mkdir -p "${HOST_OUT}"
    clang -O2 -Wall -Wextra -Werror \
      -I"${REPO_ROOT}/RustCore/vesper-ffi/include" \
      "${smoke_c}" \
      "${host_lib}" \
      -lpthread -ldl -lm \
      -o "${HOST_OUT}/ffi_c_smoke"
    "${HOST_OUT}/ffi_c_smoke"
  fi

  local dm_test="${REPO_ROOT}/Extensions/DesignSystem/test_design_media.c"
  if [[ -f "${dm_test}" ]]; then
    echo "==> [host-test] Compiling & running DesignSystem + Media C11 host tests..."
    mkdir -p "${HOST_OUT}"
    clang -std=c11 -O2 -Wall -Wextra -Werror \
      -I"${REPO_ROOT}/Extensions/DesignSystem" \
      -I"${REPO_ROOT}/Extensions/Media" \
      "${dm_test}" \
      "${REPO_ROOT}/Extensions/DesignSystem/vesper_design_tokens_c.c" \
      "${REPO_ROOT}/Extensions/Media/vesper_media_policy_c.c" \
      -lm \
      -o "${HOST_OUT}/vesper_design_media_test"
    "${HOST_OUT}/vesper_design_media_test"
  fi

  local perf_test="${REPO_ROOT}/Extensions/Performance/Tests/test_perf_policy.c"
  if [[ -f "${perf_test}" ]]; then
    echo "==> [host-test] Compiling & running Performance C11 host tests..."
    mkdir -p "${HOST_OUT}"
    clang -std=c11 -O2 -Wall -Wextra -Werror \
      -I"${REPO_ROOT}/RustCore/vesper-ffi/include" \
      -I"${REPO_ROOT}/Extensions/Performance/Core" \
      "${perf_test}" \
      "${REPO_ROOT}/Extensions/Performance/Core/vesper_perf_policy.c" \
      -o "${HOST_OUT}/test_perf_policy"
    "${HOST_OUT}/test_perf_policy"
  fi

  local shield_test="${REPO_ROOT}/WebKitShield/test_vesper_security_invariants.c"
  if [[ -f "${shield_test}" ]]; then
    echo "==> [host-test] Running WebKitShield & Security invariants host test..."
    mkdir -p "${HOST_OUT}"
    clang -std=c11 -O2 -Wall -Wextra -Werror "${shield_test}" -o "${HOST_OUT}/test_vesper_security_invariants"
    "${HOST_OUT}/test_vesper_security_invariants"
  fi
}

cmd_checksums() {
  echo "==> [checksums] Generating Artifacts/SHA256SUMS.txt..."
  mkdir -p "${REPO_ROOT}/Artifacts"
  : > "${SUMS_FILE}"
  if [[ -d "${ART_LIBS}" ]]; then
    (
      cd "${REPO_ROOT}/Artifacts"
      find libs -maxdepth 2 -type f | sort | while read -r rel; do
        sha256sum "${rel}" >> "${SUMS_FILE}"
      done
    )
  fi
  echo "    Wrote ${SUMS_FILE} ($(wc -l < "${SUMS_FILE}") entries)"
}

cmd_verify() {
  echo "==> [verify] Secret hygiene scan..."
  python3 "${REPO_ROOT}/Scripts/check_secrets.py" --root "${REPO_ROOT}"

  echo "==> [verify] No-WebKit static & binary artifact audit..."
  local art_args=()
  for f in \
    "${ART_LIBS}/libvesper_ffi.a" \
    "${ART_LIBS}/libvesper_objc_ios.a" \
    "${ART_LIBS}/libvesper_design_media_arm64.a" \
    "${ART_LIBS}/libvesper_perf_policy_arm64.a" \
    "${ART_LIBS}/VesperWebKitShieldBridge.o" \
    "${ART_LIBS}/VesperFirefoxDLauncher.o" \
    "${ART_LIBS}/VesperSecurityCenter.o"; do
    if [[ -f "${f}" ]]; then
      art_args+=(--artifact "${f}")
    fi
  done
  python3 "${REPO_ROOT}/Scripts/verify_no_webkit.py" --root "${REPO_ROOT}" "${art_args[@]}"
  cmd_checksums
}

TARGET="${1:-}"
if [[ -z "${TARGET}" ]]; then
  usage
fi

case "${TARGET}" in
  rust-host) cmd_rust_host ;;
  rust-ios)  cmd_rust_ios ;;
  objc-ios)  cmd_objc_ios ;;
  host-test) cmd_host_test ;;
  checksums) cmd_checksums ;;
  verify)    cmd_verify ;;
  all)
    cmd_rust_host
    cmd_rust_ios
    cmd_objc_ios
    cmd_host_test
    cmd_verify
    ;;
  *)
    usage
    ;;
esac
