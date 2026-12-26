#!/usr/bin/env python3
"""
Vesper Secret Hygiene Scanner

Scans Vesper-owned files for accidentally committed secrets, tokens, private keys,
hardcoded Telegram API hashes, or unignored local secret config files.

Never prints matched secret values; outputs only file path, line number, rule ID,
and a redacted summary.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Iterable


SKIP_DIRS = {
    ".git",
    "Telegram-iOS",
    "tdlib-ios",
    "linux-swift-lab",
    "target",
    "build",
    ".theos",
    "__pycache__",
    "node_modules",
    "out",
    "Artifacts",
}

SKIP_FILES = {
    "Secrets.local.xcconfig",
    "Secrets.example.xcconfig",
}

BINARY_EXTENSIONS = {
    ".png", ".jpg", ".jpeg", ".gif", ".ico", ".icns", ".webp",
    ".a", ".o", ".dylib", ".so", ".ipa", ".zip", ".tar", ".gz", ".xz",
    ".pdf", ".ttf", ".otf", ".woff", ".woff2", ".bin", ".dsym", ".plist",
    ".car", ".nib", ".storyboardc",
}

PLACEHOLDER_TOKENS = (
    "replace_with",
    "example",
    "placeholder",
    "redacted",
    "dummy",
    "fake",
    "sample",
    "your_private",
    "0123456789abcdef",
    "abcdef0123456789",
    "$(telegram_api_hash)",
    "deadbeef",
)


@dataclass
class Finding:
    rule: str
    severity: str
    file: str
    line: int
    message: str


RULES: list[tuple[str, str, re.Pattern[str], str]] = [
    (
        "PRIVATE_KEY_BLOCK",
        "HIGH",
        re.compile(r"-----BEGIN (?:RSA |EC |DSA |OPENSSH |ENCRYPTED )?PRIVATE KEY-----"),
        "Private key block detected",
    ),
    (
        "TELEGRAM_API_HASH_HARDCODED",
        "HIGH",
        re.compile(
            r"(?i)(?:VESPER_TELEGRAM_API_HASH|TELEGRAM_API_HASH|api_hash|apiHash)"
            r"\s*[:=]\s*['\"]?([0-9a-f]{32})['\"]?"
        ),
        "Hardcoded 32-hex Telegram API hash assignment detected",
    ),
    (
        "TELEGRAM_BOT_TOKEN",
        "HIGH",
        re.compile(r"\b\d{8,11}:AA[A-Za-z0-9_-]{32,}\b"),
        "Possible Telegram bot token detected",
    ),
    (
        "AWS_ACCESS_KEY",
        "HIGH",
        re.compile(r"\bAKIA[0-9A-Z]{16}\b"),
        "Possible AWS access key ID detected",
    ),
    (
        "GITHUB_TOKEN",
        "HIGH",
        re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{30,}\b"),
        "Possible GitHub personal/app token detected",
    ),
    (
        "OPENAI_OR_GENERIC_SK",
        "MEDIUM",
        re.compile(r"\bsk-(?:proj-)?[A-Za-z0-9_-]{32,}\b"),
        "Possible API secret key (sk-...) detected",
    ),
    (
        "APPLE_P12_PASSWORD",
        "MEDIUM",
        re.compile(r"(?i)(?:p12_password|provisioning_password)\s*[:=]\s*['\"]([^'\"]{6,})['\"]"),
        "Possible hardcoded signing password detected",
    ),
]


def is_placeholder(line_lower: str) -> bool:
    return any(tok in line_lower for tok in PLACEHOLDER_TOKENS)


def iter_files(root: Path) -> Iterable[Path]:
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [
            d for d in sorted(dirnames)
            if d not in SKIP_DIRS and not d.endswith(".dSYM")
        ]
        rel_dir = Path(dirpath).relative_to(root)
        for name in sorted(filenames):
            if name in SKIP_FILES:
                continue
            p = Path(dirpath) / name
            if p.suffix.lower() in BINARY_EXTENSIONS:
                continue
            if rel_dir.parts and rel_dir.parts[0] == "Build" and name.endswith(".log"):
                continue
            yield p


def check_gitignore(root: Path) -> list[Finding]:
    findings: list[Finding] = []
    gitignore = root / ".gitignore"
    if not gitignore.exists():
        findings.append(Finding(
            rule="MISSING_GITIGNORE",
            severity="HIGH",
            file=".gitignore",
            line=1,
            message=".gitignore missing; Config/Secrets.local.xcconfig is not protected",
        ))
        return findings

    content = gitignore.read_text(encoding="utf-8", errors="ignore")
    required_entries = [
        "Config/Secrets.local.xcconfig",
        "*.p12",
        "*.mobileprovision",
        ".env",
    ]
    for entry in required_entries:
        if entry not in content:
            findings.append(Finding(
                rule="GITIGNORE_MISSING_ENTRY",
                severity="MEDIUM",
                file=".gitignore",
                line=1,
                message=f"Recommended secret ignore pattern missing: {entry}",
            ))
    return findings


def scan_file(path: Path, root: Path) -> list[Finding]:
    findings: list[Finding] = []
    try:
        text = path.read_text(encoding="utf-8")
    except (UnicodeDecodeError, OSError):
        return findings

    rel = str(path.relative_to(root))
    for lineno, line in enumerate(text.splitlines(), start=1):
        line_lower = line.lower()
        if "no-secret-scan" in line_lower:
            continue
        for rule_id, severity, pattern, msg in RULES:
            if pattern.search(line):
                if rule_id in ("TELEGRAM_API_HASH_HARDCODED", "APPLE_P12_PASSWORD") and is_placeholder(line_lower):
                    continue
                if rule_id == "TELEGRAM_API_HASH_HARDCODED":
                    m = pattern.search(line)
                    if m and len(set(m.group(1).lower())) <= 2:
                        continue
                findings.append(Finding(
                    rule=rule_id,
                    severity=severity,
                    file=rel,
                    line=lineno,
                    message=msg,
                ))
    return findings


def main() -> int:
    parser = argparse.ArgumentParser(description="Vesper secret hygiene scanner")
    parser.add_argument("--root", default=".", help="Vesper repository root")
    parser.add_argument("--json", dest="json_out", default=None, help="Write JSON report to path")
    args = parser.parse_args()

    root = Path(args.root).resolve()
    if not root.exists():
        print(f"ERROR: root does not exist: {root}", file=sys.stderr)
        return 2

    findings: list[Finding] = []
    findings.extend(check_gitignore(root))

    files_scanned = 0
    for f in iter_files(root):
        files_scanned += 1
        findings.extend(scan_file(f, root))

    report = {
        "root": str(root),
        "files_scanned": files_scanned,
        "findings_count": len(findings),
        "status": "PASS" if not findings else "FAIL",
        "findings": [asdict(x) for x in findings],
    }

    if args.json_out:
        Path(args.json_out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.json_out).write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    print(f"Secret hygiene scan: {report['status']} ({files_scanned} files scanned, {len(findings)} findings)")
    for item in findings:
        print(f"  [{item.severity}] {item.rule} at {item.file}:{item.line} — {item.message}")

    return 0 if not findings else 1


if __name__ == "__main__":
    raise SystemExit(main())
