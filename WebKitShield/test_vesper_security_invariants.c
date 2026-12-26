// SPDX-License-Identifier: MIT
// VESPER — Host C11 Verification Test for Security invariants:
// 1. Confirms all 17 preliminary risk-indicator domains are present in VesperWebKitShieldBridge.m
// 2. Confirms zero @available( or WebKit imports exist in SecurityCenter / FirefoxD / WebKitShield
// 3. Confirms zero Safari auto-fallback calls exist in VesperFirefoxDLauncher.m
// 4. Confirms VesperSecurityCenter uses kSecAttrAccessibleWhenUnlockedThisDeviceOnly & SecRandomCopyBytes

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char *read_file_text(const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f) {
        fprintf(stderr, "FAIL: cannot open %s\n", path);
        exit(1);
    }
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    char *buf = (char *)malloc((size_t)n + 1);
    assert(buf != NULL);
    size_t got = fread(buf, 1, (size_t)n, f);
    assert(got == (size_t)n);
    buf[n] = '\0';
    fclose(f);
    return buf;
}

int main(void) {
    const char *root = "/home/deck/.gemini/antigravity/scratch/Vesper";
    char path[512];

    // 1. Verify all 17 preliminary risk-indicator domains in VesperWebKitShieldBridge.m
    snprintf(path, sizeof(path), "%s/WebKitShield/VesperWebKitShieldBridge.m", root);
    char *bridge = read_file_text(path);
    const char *risk17[17] = {
        "iosusclient.icu", "browsing-verify.com", "bbwwddx.com", "guilonn.top",
        "dgjhsfgh.top", "fenlonn.top", "selina6y.com", "maolon.top",
        "hsdjf.top", "881dfh.shop", "881dx.shop", "vej29d1vaccwiuehfbsbw.com",
        "golden-digger.art", "fgdghj.top", "hgsfdf.top", "vever3eds.com", "vrgrt4t33.com"
    };
    for (int i = 0; i < 17; ++i) {
        if (!strstr(bridge, risk17[i])) {
            fprintf(stderr, "FAIL: missing risk domain %s\n", risk17[i]);
            return 1;
        }
    }
    assert(strstr(bridge, "@available(") == NULL);
    assert(strstr(bridge, "#import <WebKit/") == NULL);
    free(bridge);

    // 2. Verify FirefoxD launcher invariants
    snprintf(path, sizeof(path), "%s/FirefoxD/VesperFirefoxDLauncher.m", root);
    char *launcher = read_file_text(path);
    assert(strstr(launcher, "org.firefoxd.ios.gecko") != NULL);
    assert(strstr(launcher, "org.neonbrowser.ios.gecko") != NULL);
    assert(strstr(launcher, "firefoxd") != NULL);
    assert(strstr(launcher, "firefox") != NULL);
    assert(strstr(launcher, "_safariFallbackUsed = NO;") != NULL);
    assert(strstr(launcher, "SFSafariViewController") == NULL);
    assert(strstr(launcher, "@available(") == NULL);
    assert(strstr(launcher, "#import <WebKit/") == NULL);
    free(launcher);

    // 3. Verify SecurityCenter invariants
    snprintf(path, sizeof(path), "%s/Extensions/SecurityCenter/VesperSecurityCenter.m", root);
    char *sc = read_file_text(path);
    assert(strstr(sc, "kSecAttrAccessibleWhenUnlockedThisDeviceOnly") != NULL);
    assert(strstr(sc, "SecRandomCopyBytes") != NULL);
    assert(strstr(sc, "LAPolicyDeviceOwnerAuthenticationWithBiometrics") != NULL);
    assert(strstr(sc, "FLOOD_WAIT") != NULL);
    assert(strstr(sc, "SESSION_REVOKED") != NULL);
    assert(strstr(sc, "AUTH_KEY_UNREGISTERED") != NULL);
    assert(strstr(sc, "AUTH_KEY_DUPLICATED") != NULL);
    assert(strstr(sc, "@available(") == NULL);
    assert(strstr(sc, "#import <WebKit/") == NULL);
    free(sc);

    printf("PASS: VESPER SECURITY/FIREFOXD/WEBKITSHIELD INVARIANT AUDIT PASSED (17/17 risk domains, 0 WebKit, 0 @available, 0 Safari fallback).\n");
    return 0;
}
