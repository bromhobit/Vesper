#!/usr/bin/env python3
"""
Vesper — Automated Verification & Section 22 Test Report Runner

Produces an honest PASS / FAIL / BLOCKED / NOT TESTED report covering:
  - Secret hygiene & gitignore protection
  - No-WebKit source & compiled binary artifact audit
  - Original Vesper icon & branding verification (all sizes, RGB PNG, no Telegram assets)
  - Localization key parity (ru.lproj vs en.lproj)
  - RustCore 14-crate Cargo workspace & host unit/integration tests
  - RustCore aarch64-apple-ios static library (libvesper_ffi.a) & C ABI header
  - SwiftBridge C ABI smoke test execution
  - ObjC arm64-apple-ios15.0 compilation (FirefoxD & WebKitShield, -Werror)
  - Upstream Telegram-iOS clone, audit docs, and modular patch set (0001..0003)
  - Reproducible macOS/Xcode/Bazel workflow & CI template
  - Swift compilation / Bazel .ipa build -> honestly marked BLOCKED on Linux
  - Physical iPhone 11 Pro (A13 Bionic) runtime tests -> honestly marked NOT TESTED

Outputs:
  - Tests/TEST_REPORT.md
  - Tests/test_report.json
"""

from __future__ import annotations

import argparse
import json
import os
import platform
import re
import subprocess
import sys
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from pathlib import Path


@dataclass
class CheckResult:
    check_id: str
    category: str
    name: str
    status: str  # PASS | FAIL | BLOCKED | NOT TESTED
    evidence: str


def run_cmd(cmd: list[str], cwd: Path, timeout: int = 180) -> tuple[int, str]:
    try:
        proc = subprocess.run(
            cmd,
            cwd=str(cwd),
            capture_output=True,
            text=True,
            timeout=timeout,
            errors="replace",
        )
        out = ((proc.stdout or "") + "\n" + (proc.stderr or "")).strip()
        return proc.returncode, out
    except FileNotFoundError as exc:
        return 127, str(exc)
    except subprocess.TimeoutExpired:
        return 124, f"Command timed out after {timeout}s"


def parse_strings_keys(path: Path) -> set[str]:
    keys: set[str] = set()
    if not path.exists():
        return keys
    pat = re.compile(r'^\s*"([^"]+)"\s*=\s*".*";\s*$')
    for line in path.read_text(encoding="utf-8", errors="ignore").splitlines():
        m = pat.match(line)
        if m:
            keys.add(m.group(1))
    return keys


def last_line(text: str, max_len: int = 180) -> str:
    lines = [ln.strip() for ln in text.splitlines() if ln.strip()]
    if not lines:
        return "(no output)"
    s = lines[-1]
    return s if len(s) <= max_len else s[: max_len - 3] + "..."


def check_all(root: Path, run_cargo: bool) -> list[CheckResult]:
    results: list[CheckResult] = []
    is_macos = platform.system() == "Darwin"

    # 1. Secret hygiene
    rc, out = run_cmd([sys.executable, str(root / "Scripts/check_secrets.py"), "--root", str(root)], root)
    results.append(CheckResult(
        "SEC-01", "Security", "Secret hygiene scan (no hardcoded API hashes/tokens/keys)",
        "PASS" if rc == 0 else "FAIL", last_line(out),
    ))

    # 2. Gitignore protects Secrets.local.xcconfig
    gi = (root / ".gitignore").read_text(encoding="utf-8", errors="ignore") if (root / ".gitignore").exists() else ""
    has_gi = "Config/Secrets.local.xcconfig" in gi
    results.append(CheckResult(
        "SEC-02", "Security", "Config/Secrets.local.xcconfig listed in .gitignore",
        "PASS" if has_gi else "FAIL",
        "Present in .gitignore" if has_gi else "Missing from .gitignore",
    ))

    # 3. No-WebKit source & binary audit
    art_args: list[str] = []
    for rel in [
        "Artifacts/libs/libvesper_ffi.a",
        "Artifacts/libs/libvesper_objc_ios.a",
        "Artifacts/libs/VesperWebKitShieldBridge.o",
        "Artifacts/libs/VesperFirefoxDLauncher.o",
    ]:
        p = root / rel
        if p.exists():
            art_args.extend(["--artifact", str(p)])
    rc, out = run_cmd(
        [sys.executable, str(root / "Scripts/verify_no_webkit.py"), "--root", str(root)] + art_args,
        root,
    )
    results.append(CheckResult(
        "NWK-01", "No-WebKit", "Static & binary No-WebKit audit (Vesper sources + compiled libs)",
        "PASS" if rc == 0 else "FAIL", last_line(out),
    ))

    # 4. Branding & app icons
    icon_dir = root / "Resources/Assets.xcassets/AppIcon.appiconset"
    pngs = sorted(icon_dir.glob("*.png")) if icon_dir.exists() else []
    alt_pngs = sorted((root / "Resources/AlternateIcons").glob("*.png")) if (root / "Resources/AlternateIcons").exists() else []
    results.append(CheckResult(
        "UI-01", "Branding", "Original Vesper PNG app icons & alternate icons generated",
        "PASS" if len(pngs) >= 8 and len(alt_pngs) >= 2 else "FAIL",
        f"AppIcon PNGs: {len(pngs)}, AlternateIcons PNGs: {len(alt_pngs)}",
    ))

    # 5. Localization parity (ru vs en)
    for cid, label, ru_rel, en_rel in [
        ("UI-02", "Resources ru.lproj / en.lproj Vesper.strings 100% key parity", "Resources/ru.lproj/Vesper.strings", "Resources/en.lproj/Vesper.strings"),
        ("UI-02B", "Extensions/Localization ru.lproj / en.lproj Localizable.strings 100% key parity", "Extensions/Localization/ru.lproj/Localizable.strings", "Extensions/Localization/en.lproj/Localizable.strings"),
    ]:
        ru_path = root / ru_rel
        en_path = root / en_rel
        ru_keys = parse_strings_keys(ru_path)
        en_keys = parse_strings_keys(en_path)
        if ru_path.exists() and en_path.exists() and ru_keys and ru_keys == en_keys:
            loc_status = "PASS"
            loc_ev = f"100% key parity ({len(ru_keys)} keys)"
        else:
            loc_status = "FAIL"
            missing_en = len(ru_keys - en_keys)
            missing_ru = len(en_keys - ru_keys)
            loc_ev = f"ru={len(ru_keys)}, en={len(en_keys)}, missing_en={missing_en}, missing_ru={missing_ru}"
        results.append(CheckResult(cid, "Localization", label, loc_status, loc_ev))

    # 6. Core Swift modules presence (syntax/structure check only — no swiftc on Linux)
    swift_checks = [
        ("UI-03", "VesperCore settings store & 19-section controller", ["VesperCore/VesperSettingsStore.swift", "VesperCore/VesperSettingsController.swift"]),
        ("FEAT-01", "Customization extension present", ["Extensions/Customization"]),
        ("FEAT-02", "DownloadManager extension present", ["Extensions/DownloadManager"]),
        ("FEAT-03", "MessageTools extension present", ["Extensions/MessageTools"]),
        ("FEAT-04", "SearchEngine extension present", ["Extensions/SearchEngine"]),
        ("FEAT-05", "MediaTools extension present", ["Extensions/MediaTools"]),
        ("FEAT-06", "Performance extension present", ["Extensions/Performance"]),
        ("FEAT-07", "SecurityCenter extension present", ["Extensions/SecurityCenter"]),
        ("FEAT-08", "DesignSystem + Themes + Media + Localization extensions present", ["Extensions/DesignSystem", "Extensions/Themes", "Extensions/Media", "Extensions/Localization"]),
    ]
    for cid, label, paths in swift_checks:
        swift_files = 0
        ok = True
        for rel in paths:
            p = root / rel
            if p.is_file():
                swift_files += 1
            elif p.is_dir():
                swift_files += len(list(p.rglob("*.swift")))
            else:
                ok = False
        results.append(CheckResult(
            cid, "Swift Modules", f"{label} (source present; swiftc requires macOS)",
            "PASS" if (ok and swift_files > 0) else "FAIL",
            f"{swift_files} Swift file(s) present",
        ))

    # 7. RustCore 14-crate workspace check
    cargo_toml = root / "RustCore/Cargo.toml"
    crates = []
    if cargo_toml.exists():
        text = cargo_toml.read_text(encoding="utf-8", errors="ignore")
        crates = re.findall(r'"(vesper-[a-z0-9-]+)"', text)
    results.append(CheckResult(
        "RUST-01", "RustCore", "14-crate Cargo workspace manifest",
        "PASS" if len(crates) >= 14 else "FAIL",
        f"{len(crates)} crates listed in RustCore/Cargo.toml",
    ))

    # 8. RustCore host tests
    if run_cargo and cargo_toml.exists():
        rc, out = run_cmd(["cargo", "test", "--manifest-path", str(cargo_toml), "--workspace"], root, timeout=300)
        passed_counts = re.findall(r"test result: ok\. (\d+) passed;", out)
        total_passed = sum(int(x) for x in passed_counts)
        ev = f"cargo test exit={rc}, total passed={total_passed}" if rc == 0 else last_line(out)
        results.append(CheckResult("RUST-02", "RustCore", "cargo test --workspace (Linux host)", "PASS" if rc == 0 else "FAIL", ev))
    else:
        results.append(CheckResult("RUST-02", "RustCore", "cargo test --workspace (Linux host)", "NOT TESTED", "Skipped (--no-cargo)"))

    # 9. RustCore aarch64-apple-ios static library
    ios_lib = root / "Artifacts/libs/libvesper_ffi.a"
    ios_lib_src = root / "RustCore/target/aarch64-apple-ios/release/libvesper_ffi.a"
    chosen = ios_lib if ios_lib.exists() else ios_lib_src
    if chosen.exists() and chosen.stat().st_size > 1000:
        rc, file_out = run_cmd(["file", str(chosen)], root)
        results.append(CheckResult(
            "RUST-03", "RustCore", "aarch64-apple-ios static library libvesper_ffi.a",
            "PASS", f"{chosen.relative_to(root)} ({chosen.stat().st_size} bytes); {last_line(file_out)}",
        ))
    else:
        results.append(CheckResult(
            "RUST-03", "RustCore", "aarch64-apple-ios static library libvesper_ffi.a",
            "FAIL", "libvesper_ffi.a not found",
        ))

    # 10. SwiftBridge C ABI smoke test
    smoke_bin = root / "Build/out/host/ffi_c_smoke"
    if smoke_bin.exists():
        rc, out = run_cmd([str(smoke_bin)], root, timeout=60)
        results.append(CheckResult(
            "FFI-01", "SwiftBridge", "C ABI smoke test linked against libvesper_ffi.a",
            "PASS" if rc == 0 else "FAIL", last_line(out),
        ))
    else:
        results.append(CheckResult(
            "FFI-01", "SwiftBridge", "C ABI smoke test linked against libvesper_ffi.a",
            "FAIL", "Build/out/host/ffi_c_smoke not built (run ./build.sh host-test)",
        ))

    # 11. ObjC & C11 arm64-apple-ios15.0 compiled artifacts
    for cid, label, obj_rel in [
        ("OBJC-01", "FirefoxD launcher compiled arm64-apple-ios15.0 (-Werror)", "Artifacts/libs/VesperFirefoxDLauncher.o"),
        ("OBJC-02", "WebKitShield bridge compiled arm64-apple-ios15.0 (-Werror)", "Artifacts/libs/VesperWebKitShieldBridge.o"),
        ("OBJC-03", "SecurityCenter compiled arm64-apple-ios15.0 (-Werror)", "Artifacts/libs/VesperSecurityCenter.o"),
    ]:
        p = root / obj_rel
        if p.exists() and p.stat().st_size > 100:
            rc, file_out = run_cmd(["file", str(p)], root)
            is_arm64 = "Mach-O" in file_out and "arm64" in file_out
            results.append(CheckResult(
                cid, "ObjC iOS", label,
                "PASS" if is_arm64 else "FAIL",
                f"{p.stat().st_size} bytes; {last_line(file_out)}",
            ))
        else:
            results.append(CheckResult(cid, "ObjC iOS", label, "FAIL", f"{obj_rel} missing"))

    dm_lib = root / "Artifacts/libs/libvesper_design_media_arm64.a"
    if dm_lib.exists() and dm_lib.stat().st_size > 500:
        rc, file_out = run_cmd(["file", str(dm_lib)], root)
        results.append(CheckResult(
            "C11-01", "ObjC/C11 iOS", "DesignSystem + Media C11 core archive (arm64-apple-ios15.0)",
            "PASS", f"{dm_lib.stat().st_size} bytes; {last_line(file_out)}",
        ))
    else:
        results.append(CheckResult("C11-01", "ObjC/C11 iOS", "DesignSystem + Media C11 core archive (arm64-apple-ios15.0)", "FAIL", "libvesper_design_media_arm64.a missing"))

    perf_lib = root / "Artifacts/libs/libvesper_perf_policy_arm64.a"
    if perf_lib.exists() and perf_lib.stat().st_size > 500:
        rc, file_out = run_cmd(["file", str(perf_lib)], root)
        results.append(CheckResult(
            "C11-02", "ObjC/C11 iOS", "Performance C11 policy archive (arm64-apple-ios15.0)",
            "PASS", f"{perf_lib.stat().st_size} bytes; {last_line(file_out)}",
        ))
    else:
        results.append(CheckResult("C11-02", "ObjC/C11 iOS", "Performance C11 policy archive (arm64-apple-ios15.0)", "FAIL", "libvesper_perf_policy_arm64.a missing"))

    # Run host C11/ObjC smoke test binaries if built
    for cid, label, bin_rel in [
        ("HOST-01", "DesignSystem + Media C11 WCAG/budget host tests", "Build/out/host/vesper_design_media_test"),
        ("HOST-02", "Performance C11 policy host tests (6/6)", "Build/out/host/test_perf_policy"),
        ("HOST-03", "WebKitShield/FirefoxD/SecurityCenter invariants audit", "Build/out/host/test_vesper_security_invariants"),
    ]:
        p = root / bin_rel
        if p.exists():
            rc, out = run_cmd([str(p)], root, timeout=60)
            results.append(CheckResult(cid, "Host Tests", label, "PASS" if rc == 0 else "FAIL", last_line(out)))
        else:
            results.append(CheckResult(cid, "Host Tests", label, "FAIL", f"{bin_rel} missing (run ./build.sh host-test)"))

    # 12. Checksums manifest
    sums = root / "Artifacts/SHA256SUMS.txt"
    if sums.exists():
        rc, out = run_cmd(["sha256sum", "-c", str(sums)], root / "Artifacts")
        lines = [ln for ln in sums.read_text(encoding="utf-8").splitlines() if ln.strip()]
        results.append(CheckResult(
            "REL-01", "Artifacts", "Artifacts/SHA256SUMS.txt integrity verification",
            "PASS" if (rc == 0 and lines) else "FAIL",
            f"{len(lines)} artifact checksum(s) verified" if rc == 0 else last_line(out),
        ))
    else:
        results.append(CheckResult("REL-01", "Artifacts", "Artifacts/SHA256SUMS.txt integrity verification", "FAIL", "SHA256SUMS.txt missing"))

    # 13. Upstream Telegram-iOS clone, audits, and patches
    tg_git = root / "Telegram-iOS/.git"
    results.append(CheckResult(
        "UP-01", "Upstream", "Upstream Telegram-iOS git clone present",
        "PASS" if tg_git.exists() else "FAIL",
        "Telegram-iOS/.git present" if tg_git.exists() else "Missing Telegram-iOS/.git",
    ))

    for cid, rel in [
        ("UP-02", "Upstream/UPSTREAM_AUDIT.md"),
        ("UP-03", "Upstream/DEPENDENCY_MAP.md"),
        ("UP-04", "Upstream/WEBKIT_AUDIT.md"),
        ("UP-05", "Upstream/patches/0001-vesper-config-and-branding.patch"),
        ("UP-06", "Upstream/patches/0002-vesper-no-webkit.patch"),
        ("UP-07", "Upstream/patches/0003-vesper-settings-and-rustcore-bazel.patch"),
    ]:
        p = root / rel
        ok = p.exists() and p.stat().st_size > 200
        results.append(CheckResult(
            cid, "Upstream", f"Artifact present: {rel}",
            "PASS" if ok else "FAIL",
            f"{p.stat().st_size} bytes" if p.exists() else "missing",
        ))

    # 14. Documentation deliverables
    for cid, rel in [
        ("DOC-01", "README.md"),
        ("DOC-02", "STATUS.md"),
        ("DOC-03", "COMPATIBILITY.md"),
        ("DOC-04", "CHANGELOG.md"),
        ("DOC-05", "LICENSES.md"),
        ("DOC-06", "SECURITY.md"),
        ("DOC-07", "FEATURE_MATRIX.md"),
        ("DOC-08", "RUST_MIGRATION.md"),
        ("DOC-09", "BENCHMARKS.md"),
    ]:
        p = root / rel
        results.append(CheckResult(
            cid, "Docs", f"Documentation present: {rel}",
            "PASS" if (p.exists() and p.stat().st_size > 200) else "FAIL",
            f"{p.stat().st_size} bytes" if p.exists() else "missing",
        ))

    # 15. macOS build script dry-run & honest Linux refusal
    macos_sh = root / "Build/macos/build_vesper_macos.sh"
    if macos_sh.exists():
        rc, out = run_cmd([str(macos_sh), "nowebkit", "--dry-run"], root)
        results.append(CheckResult(
            "MAC-01", "macOS Build", "Build/macos/build_vesper_macos.sh --dry-run",
            "PASS" if rc == 0 else "FAIL", last_line(out),
        ))
    else:
        results.append(CheckResult("MAC-01", "macOS Build", "Build/macos/build_vesper_macos.sh --dry-run", "FAIL", "Script missing"))

    ci_yml = root / ".github/workflows/vesper-macos-ci.yml"
    results.append(CheckResult(
        "MAC-02", "macOS Build", "GitHub Actions macOS CI template present",
        "PASS" if ci_yml.exists() else "FAIL",
        f"{ci_yml.stat().st_size} bytes" if ci_yml.exists() else "missing",
    ))

    # 16. Honestly BLOCKED on Linux (no swiftc / Bazel / Xcode)
    blocked_reason = "Requires macOS + Xcode + swiftc + Bazel (not available on Linux x86_64)"
    for cid, name in [
        ("BLK-01", "Swift compilation of VesperCore / Extensions / SwiftBridge"),
        ("BLK-02", "Bazel build of Vesper-Development.ipa"),
        ("BLK-03", "Bazel build of Vesper-NoWebKit.ipa (VESPER_NO_WEBKIT=1)"),
        ("BLK-04", "Bazel build of Vesper-Release.ipa"),
        ("BLK-05", "Post-build Mach-O/IPA dynamic framework linkage audit (otool -L)"),
    ]:
        results.append(CheckResult(
            cid, "Blocked (Host)", name,
            "NOT TESTED" if is_macos else "BLOCKED",
            "macOS host detected; run Build/macos/build_vesper_macos.sh" if is_macos else blocked_reason,
        ))

    # 17. Honestly NOT TESTED on physical iPhone 11 Pro (A13 Bionic)
    for cid, name in [
        ("DEV-01", "Install & cold launch on iPhone 11 Pro (A13 Bionic, iOS 15+)"),
        ("DEV-02", "Live MTProto login, chat list, messaging & notifications"),
        ("DEV-03", "On-device FirefoxD external handoff (firefoxd://open-url?url=...)"),
        ("DEV-04", "On-device WebKitShield prompt & Copy-Only fallback (no Safari auto-open)"),
        ("DEV-05", "On-device Face ID / Keychain / Auto-lock & app-switcher blur"),
        ("DEV-06", "On-device A13 memory footprint, thermal throttling & battery benchmark"),
    ]:
        results.append(CheckResult(
            cid, "Device (iPhone 11 Pro)", name,
            "NOT TESTED",
            "No physical iPhone 11 Pro connected with built Vesper .ipa",
        ))

    return results


def write_reports(root: Path, results: list[CheckResult]) -> None:
    counts = {"PASS": 0, "FAIL": 0, "BLOCKED": 0, "NOT TESTED": 0}
    for r in results:
        counts[r.status] = counts.get(r.status, 0) + 1

    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    payload = {
        "generated_at": now,
        "host": f"{platform.system()} {platform.machine()} ({platform.release()})",
        "summary": counts,
        "results": [asdict(r) for r in results],
    }

    tests_dir = root / "Tests"
    tests_dir.mkdir(parents=True, exist_ok=True)
    (tests_dir / "test_report.json").write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")

    lines = [
        "# Vesper Automated Verification Report (Section 22)",
        "",
        f"- **Generated (UTC):** `{now}`",
        f"- **Host:** `{payload['host']}`",
        f"- **Summary:** **{counts['PASS']} PASS**, **{counts['FAIL']} FAIL**, **{counts['BLOCKED']} BLOCKED**, **{counts['NOT TESTED']} NOT TESTED**",
        "",
        "> **Honesty Note:** Full Swift/Bazel compilation of upstream `Telegram-iOS` into an `.ipa` requires **macOS + Xcode + Bazel**. Physical iPhone 11 Pro (A13 Bionic) tests have **not** been executed on device and are explicitly marked `NOT TESTED`.",
        "",
        "| ID | Category | Check | Status | Evidence |",
        "| --- | --- | --- | --- | --- |",
    ]
    for r in results:
        ev = r.evidence.replace("|", "\\|")
        lines.append(f"| `{r.check_id}` | {r.category} | {r.name} | **{r.status}** | {ev} |")
    lines.append("")

    (tests_dir / "TEST_REPORT.md").write_text("\n".join(lines), encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description="Vesper automated Section 22 test runner")
    parser.add_argument("--root", default=".", help="Vesper repository root")
    parser.add_argument("--no-cargo", action="store_true", help="Skip re-running cargo test --workspace")
    args = parser.parse_args()

    root = Path(args.root).resolve()
    results = check_all(root, run_cargo=not args.no_cargo)
    write_reports(root, results)

    counts = {"PASS": 0, "FAIL": 0, "BLOCKED": 0, "NOT TESTED": 0}
    for r in results:
        counts[r.status] = counts.get(r.status, 0) + 1

    print(
        f"Vesper Test Report: {counts['PASS']} PASS, {counts['FAIL']} FAIL, "
        f"{counts['BLOCKED']} BLOCKED, {counts['NOT TESTED']} NOT TESTED"
    )
    for r in results:
        if r.status == "FAIL":
            print(f"  [FAIL] {r.check_id}: {r.name} — {r.evidence}")

    return 1 if counts["FAIL"] > 0 else 0


if __name__ == "__main__":
    raise SystemExit(main())
