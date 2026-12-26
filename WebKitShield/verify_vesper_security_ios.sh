#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Cross-compiles Vesper SecurityCenter, FirefoxD & WebKitShield ObjC modules for arm64-apple-ios15.0
# using Theos Clang + iPhoneOS SDK on Linux, verifies ZERO WebKit / @available references,
# and archives libVesperSecurity.a.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-/tmp/vesper_security_ios_check}"
THEOS_DIR="${THEOS:-/home/deck/theos}"
CLANG="$THEOS_DIR/toolchain/linux/iphone/bin/clang"
AR="$THEOS_DIR/toolchain/linux/iphone/bin/llvm-ar"
NM="$THEOS_DIR/toolchain/linux/iphone/bin/llvm-nm"
OTOOL="$THEOS_DIR/toolchain/linux/iphone/bin/otool"
SDK="$THEOS_DIR/sdks/iPhoneOS16.5.sdk"

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

COMMON_FLAGS=(
    -target arm64-apple-ios15.0
    -isysroot "$SDK"
    -miphoneos-version-min=15.0
    -fobjc-arc
    -Wall -Wextra -Werror
    -I"$ROOT/Extensions/SecurityCenter"
    -I"$ROOT/FirefoxD"
    -I"$ROOT/WebKitShield"
)

SOURCES=(
    "$ROOT/WebKitShield/VesperWebKitShieldBridge.m"
    "$ROOT/FirefoxD/VesperFirefoxDLauncher.m"
    "$ROOT/Extensions/SecurityCenter/VesperSecurityCenter.m"
)

OBJS=()
for src in "${SOURCES[@]}"; do
    base="$(basename "${src%.m}")"
    obj="$OUT_DIR/${base}.o"
    "$CLANG" "${COMMON_FLAGS[@]}" -c "$src" -o "$obj"
    OBJS+=("$obj")
    echo "  OK  $base.m"
done

"$AR" rcs "$OUT_DIR/libVesperSecurity.a" "${OBJS[@]}"

# Static audit: ZERO @available() and ZERO Apple WebKit/WK* symbols in compiled objects.
# (Excludes our own VesperWebKitShieldBridge class name!)
if "$NM" -u "$OUT_DIR/libVesperSecurity.a" | grep -v "VesperWebKitShieldBridge" | grep -qiE "WebKit|_WKWebView|_WKWebsiteDataStore|isPlatformVersionAtLeast|isOSVersionAtLeast"; then
    echo "FAIL: Forbidden WebKit or @available runtime symbol found!" >&2
    exit 1
fi

# Smoke-link Mach-O arm64 executable.
cat > "$OUT_DIR/smoke_main.m" <<'EOF'
#import <UIKit/UIKit.h>
#import "VesperWebKitShieldBridge.h"
#import "VesperFirefoxDLauncher.h"
#import "VesperSecurityCenter.h"

int main(int argc, char *argv[]) {
    @autoreleasepool {
        (void)argc; (void)argv;
        VesperWebKitShieldBridge *bridge = [[VesperWebKitShieldBridge alloc] init];
        VesperFirefoxDLauncher *launcher = [[VesperFirefoxDLauncher alloc] initWithShieldBridge:bridge transport:nil];
        VesperSecurityCenter *sc = [[VesperSecurityCenter alloc] initWithPolicy:nil];
        (void)launcher; (void)sc;
        return 0;
    }
}
EOF

"$CLANG" "${COMMON_FLAGS[@]}" \
    "$OUT_DIR/smoke_main.m" \
    "$OUT_DIR/libVesperSecurity.a" \
    -framework UIKit -framework Foundation -framework Security -framework LocalAuthentication \
    -o "$OUT_DIR/vesper_security_smoke_arm64"

echo "PASS: Linked Mach-O binary:"
file "$OUT_DIR/vesper_security_smoke_arm64"
echo "Linked frameworks:"
"$OTOOL" -L "$OUT_DIR/vesper_security_smoke_arm64"
if "$OTOOL" -L "$OUT_DIR/vesper_security_smoke_arm64" | grep -qi webkit; then
    echo "FAIL: WebKit linked!" >&2
    exit 1
fi
echo "OK: ZERO WebKit linkage & ZERO @available refs verified."
