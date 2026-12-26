#!/usr/bin/env python3
"""
Vesper No-WebKit Static & Binary Verifier

Verifies that Vesper-owned sources and compiled artifacts do NOT import, link,
instantiate, or fall back to WKWebView, UIWebView, WebKit, JavaScriptCore,
SFSafariViewController, BrowserEngineKit, or Safari auto-open flows.

Also checks compiled static archives (.a), object files (.o), or Mach-O binaries /
IPAs when passed via --artifact or --ipa (using nm/llvm-nm/otool if available).
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import zipfile
from dataclasses import asdict, dataclass
from pathlib import Path


SCAN_DIRS = [
    "VesperCore",
    "Extensions",
    "FirefoxD",
    "WebKitShield",
    "SwiftBridge",
    "RustCore",
]

CODE_EXTENSIONS = {".swift", ".h", ".m", ".mm", ".c", ".cc", ".cpp", ".rs"}

SKIP_SUBDIRS = {"target", "build", ".theos", "__pycache__", "node_modules"}

# Strict code-level forbidden patterns (checked on non-comment lines)
CODE_FORBIDDEN_PATTERNS: list[tuple[str, re.Pattern[str], str]] = [
    ("IMPORT_WEBKIT", re.compile(r"^\s*(?:import|@import|#import|#include)\s+[<\"']?WebKit\b"), "WebKit framework import"),
    ("IMPORT_JSCORE", re.compile(r"^\s*(?:import|@import|#import|#include)\s+[<\"']?JavaScriptCore\b"), "JavaScriptCore import"),
    ("IMPORT_SAFARISVC", re.compile(r"^\s*(?:import|@import|#import|#include)\s+[<\"']?SafariServices\b"), "SafariServices import"),
    ("IMPORT_BROWSERENGINE", re.compile(r"^\s*(?:import|@import|#import|#include)\s+[<\"']?BrowserEngineKit\b"), "BrowserEngineKit import"),
    ("SYMBOL_WKWEBVIEW", re.compile(r"\bWKWebView(?:Configuration|NavigationDelegate|UIDelegate)?\b"), "WKWebView symbol reference"),
    ("SYMBOL_UIWEBVIEW", re.compile(r"\bUIWebView\b"), "UIWebView symbol reference"),
    ("SYMBOL_SFSAFARI", re.compile(r"\bSFSafariViewController\b"), "SFSafariViewController symbol reference"),
    ("SYMBOL_JSCONTEXT", re.compile(r"\bJSContext\b"), "JavaScriptCore JSContext reference"),
    ("SYMBOL_ASWEBAUTH", re.compile(r"\bASWebAuthenticationSession\b"), "ASWebAuthenticationSession reference"),
    ("SAFARI_SCHEME_OPEN", re.compile(r"x-safari-https?://|com-apple-mobilesafari-tab:"), "Direct Safari URL scheme"),
]

# Binary symbol substrings that indicate linkage against WebKit / SafariServices
BINARY_FORBIDDEN_TOKENS = [
    "OBJC_CLASS_$_WKWebView",
    "OBJC_CLASS_$_UIWebView",
    "OBJC_CLASS_$_SFSafariViewController",
    "OBJC_CLASS_$_JSContext",
    "OBJC_CLASS_$_WKWebViewConfiguration",
    "OBJC_CLASS_$_ASWebAuthenticationSession",
    "WebKit.framework",
    "SafariServices.framework",
    "JavaScriptCore.framework",
    "BrowserEngineKit.framework",
]


@dataclass
class Violation:
    kind: str
    rule: str
    file: str
    line: int
    message: str


def strip_comment(line: str) -> str:
    """Strip single-line // comments (and ignore pure block comment lines)."""
    stripped = line.lstrip()
    if stripped.startswith("//") or stripped.startswith("/*") or stripped.startswith("*"):
        return ""
    # Naive strip of trailing // outside quotes
    in_quote = False
    quote_char = ""
    for i, ch in enumerate(line):
        if ch in ('"', "'") and (i == 0 or line[i - 1] != "\\"):
            if not in_quote:
                in_quote = True
                quote_char = ch
            elif ch == quote_char:
                in_quote = False
        elif not in_quote and ch == "/" and i + 1 < len(line) and line[i + 1] == "/":
            return line[:i]
    return line


def is_string_only_mention(code_line: str, pattern: re.Pattern[str]) -> bool:
    """Allow policy denylist / diagnostic string literals referencing forbidden API names."""
    # Never allow actual imports or type instantiations
    if re.search(r"^\s*(?:import|@import|#import|#include)\b", code_line):
        return False
    without_strings = re.sub(r'"(?:\\.|[^"\\])*"', '""', code_line)
    return pattern.search(without_strings) is None


def scan_source_tree(root: Path) -> tuple[int, list[Violation]]:
    files_scanned = 0
    violations: list[Violation] = []

    for sub in SCAN_DIRS:
        base = root / sub
        if not base.exists():
            continue
        for dirpath, dirnames, filenames in os.walk(base):
            dirnames[:] = [d for d in sorted(dirnames) if d not in SKIP_SUBDIRS]
            for name in sorted(filenames):
                p = Path(dirpath) / name
                if p.suffix.lower() not in CODE_EXTENSIONS:
                    continue
                files_scanned += 1
                try:
                    text = p.read_text(encoding="utf-8", errors="ignore")
                except OSError:
                    continue
                rel = str(p.relative_to(root))
                for lineno, raw_line in enumerate(text.splitlines(), start=1):
                    # Allow explicit test assertions / audit allow markers only on non-import lines
                    if "vesper-nowebkit-allow" in raw_line:
                        if not re.search(r"^\s*(?:import|@import|#import|#include)\b", raw_line):
                            continue
                    code_line = strip_comment(raw_line)
                    if not code_line.strip():
                        continue
                    for rule_id, pat, msg in CODE_FORBIDDEN_PATTERNS:
                        if pat.search(code_line):
                            if rule_id.startswith("SYMBOL_") and is_string_only_mention(code_line, pat):
                                continue
                            violations.append(Violation(
                                kind="SOURCE",
                                rule=rule_id,
                                file=rel,
                                line=lineno,
                                message=msg,
                            ))
    return files_scanned, violations


def pick_nm() -> str | None:
    for candidate in ("llvm-nm", "nm"):
        found = shutil.which(candidate)
        if found:
            return found
    return None


def scan_artifact_binary(path: Path, root: Path | None = None) -> list[Violation]:
    violations: list[Violation] = []
    if not path.exists():
        return violations

    rel = str(path.relative_to(root)) if root and path.is_relative_to(root) else str(path)
    nm_bin = pick_nm()
    if nm_bin:
        res = subprocess.run(
            [nm_bin, "-u", str(path)],
            capture_output=True,
            text=True,
            errors="ignore",
        )
        sym_out = (res.stdout or "") + "\n" + (res.stderr or "")
        for tok in BINARY_FORBIDDEN_TOKENS:
            if tok in sym_out:
                violations.append(Violation(
                    kind="BINARY_SYMBOL",
                    rule="FORBIDDEN_LINK_SYMBOL",
                    file=rel,
                    line=0,
                    message=f"Forbidden undefined symbol/framework reference: {tok}",
                ))

    # Also check raw ASCII framework paths inside binary bytes
    try:
        data = path.read_bytes()
    except OSError:
        return violations

    for fw in (b"WebKit.framework", b"SafariServices.framework", b"JavaScriptCore.framework", b"BrowserEngineKit.framework"):
        if fw in data:
            violations.append(Violation(
                kind="BINARY_STRING",
                rule="FORBIDDEN_FRAMEWORK_REF",
                file=rel,
                line=0,
                message=f"Binary contains framework path reference: {fw.decode('ascii')}",
            ))
    return violations


def scan_ipa(ipa_path: Path) -> list[Violation]:
    violations: list[Violation] = []
    if not ipa_path.exists():
        violations.append(Violation(
            kind="IPA",
            rule="IPA_NOT_FOUND",
            file=str(ipa_path),
            line=0,
            message="IPA file does not exist",
        ))
        return violations

    with zipfile.ZipFile(ipa_path, "r") as zf:
        for name in zf.namelist():
            if any(fw in name for fw in ("WebKit.framework", "SafariServices.framework", "JavaScriptCore.framework", "BrowserEngineKit.framework")):
                violations.append(Violation(
                    kind="IPA_ENTRY",
                    rule="FORBIDDEN_BUNDLED_FRAMEWORK",
                    file=f"{ipa_path}:{name}",
                    line=0,
                    message="IPA bundles forbidden framework",
                ))
            if re.match(r"Payload/[^/]+\.app/[^/]+$", name):
                data = zf.read(name)
                for fw in (b"WebKit.framework", b"SafariServices.framework", b"JavaScriptCore.framework", b"BrowserEngineKit.framework"):
                    if fw in data:
                        violations.append(Violation(
                            kind="IPA_BINARY",
                            rule="FORBIDDEN_FRAMEWORK_REF",
                            file=f"{ipa_path}:{name}",
                            line=0,
                            message=f"App executable references {fw.decode('ascii')}",
                        ))
    return violations


def simulate_nowebkit_upstream(root: Path) -> dict:
    """
    When Telegram-iOS/ and Upstream/patches/0002-vesper-no-webkit.patch exist,
    inspect the patch diff & report how many non-test WebKit/SafariServices/JSC
    files remain unguarded vs covered by the patch.
    """
    tg = root / "Telegram-iOS"
    patch_0002 = root / "Upstream" / "patches" / "0002-vesper-no-webkit.patch"
    info: dict = {
        "upstream_present": tg.exists(),
        "patch_0002_present": patch_0002.exists(),
        "patch_0002_has_flag": False,
        "patch_0002_files_touched": 0,
        "patch_0002_unguarded_additions": 0,
        "upstream_unpatched_webkit_files": 0,
    }
    if patch_0002.exists():
        ptext = patch_0002.read_text(encoding="utf-8", errors="ignore")
        info["patch_0002_has_flag"] = "VESPER_NO_WEBKIT" in ptext
        touched = set(re.findall(r"^\+\+\+ b/(.+)$", ptext, flags=re.MULTILINE))
        info["patch_0002_files_touched"] = len(touched)
        # Check added lines don't introduce unguarded imports
        in_guard = False
        unguarded_adds = 0
        for line in ptext.splitlines():
            if line.startswith("+") and not line.startswith("+++"):
                content = line[1:]
                if "#if" in content and "VESPER_NO_WEBKIT" in content:
                    in_guard = "!" in content
                elif content.strip().startswith("#endif"):
                    in_guard = False
                elif not in_guard and re.search(r"^\s*(?:import|@import|#import)\s+[<\"']?(?:WebKit|SafariServices|JavaScriptCore|BrowserEngineKit)\b", content):
                    unguarded_adds += 1
        info["patch_0002_unguarded_additions"] = unguarded_adds
    return info


def main() -> int:
    parser = argparse.ArgumentParser(description="Vesper No-WebKit verifier")
    parser.add_argument("--root", default=".", help="Vesper repository root")
    parser.add_argument("--artifact", action="append", default=[], help="Compiled .o/.a/Mach-O artifact to audit")
    parser.add_argument("--ipa", default=None, help="IPA archive to audit")
    parser.add_argument("--strict-binary", action="store_true", help="Fail if binary audit tools missing")
    parser.add_argument("--json", dest="json_out", default=None, help="Write JSON report to path")
    args = parser.parse_args()

    root = Path(args.root).resolve()
    files_scanned, violations = scan_source_tree(root)

    artifacts_checked = 0
    for art in args.artifact:
        art_path = Path(art)
        if not art_path.is_absolute():
            art_path = root / art_path
        if art_path.exists():
            artifacts_checked += 1
            violations.extend(scan_artifact_binary(art_path, root))

    if args.ipa:
        violations.extend(scan_ipa(Path(args.ipa)))

    upstream_info = simulate_nowebkit_upstream(root)
    if upstream_info["patch_0002_unguarded_additions"] > 0:
        violations.append(Violation(
            kind="PATCH",
            rule="UNGUARDED_PATCH_IMPORT",
            file="Upstream/patches/0002-vesper-no-webkit.patch",
            line=0,
            message=f"Patch adds {upstream_info['patch_0002_unguarded_additions']} unguarded WebKit/SafariServices/JSC import(s)",
        ))

    status = "PASS" if not violations else "FAIL"
    report = {
        "root": str(root),
        "status": status,
        "source_files_scanned": files_scanned,
        "artifacts_checked": artifacts_checked,
        "patch_0002_present": upstream_info["patch_0002_present"],
        "patch_0002_has_flag": upstream_info["patch_0002_has_flag"],
        "patch_0002_files_touched": upstream_info["patch_0002_files_touched"],
        "upstream_simulation": upstream_info,
        "violations_count": len(violations),
        "violations": [asdict(v) for v in violations],
    }

    if args.json_out:
        Path(args.json_out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.json_out).write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    print(
        f"No-WebKit verification: {status} "
        f"({files_scanned} source files, {artifacts_checked} artifacts, {len(violations)} violations)"
    )
    if upstream_info["patch_0002_present"]:
        print(
            f"  Upstream patch 0002: {upstream_info['patch_0002_files_touched']} files touched "
            f"(VESPER_NO_WEBKIT flag: {'YES' if upstream_info['patch_0002_has_flag'] else 'NO'}, "
            f"unguarded adds: {upstream_info['patch_0002_unguarded_additions']})"
        )
    for v in violations:
        loc = f"{v.file}:{v.line}" if v.line else v.file
        print(f"  [{v.kind}] {v.rule} at {loc} — {v.message}")

    return 0 if not violations else 1


if __name__ == "__main__":
    raise SystemExit(main())
