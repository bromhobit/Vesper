#!/usr/bin/env bash
# Vesper — Linux Host RustCore Benchmark Runner
# Runs real cargo benchmarks in RustCore/vesper-benchmarks and saves exact output.
# NOTE: Linux host numbers are NOT iPhone 11 Pro (A13 Bionic) measurements.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
MANIFEST="${REPO_ROOT}/RustCore/Cargo.toml"
OUT_TXT="${SCRIPT_DIR}/host_benchmark_latest.txt"

if [[ ! -f "${MANIFEST}" ]]; then
  echo "ERROR: Missing RustCore workspace manifest: ${MANIFEST}" >&2
  exit 1
fi

echo "Running Vesper RustCore benchmarks on host ($(uname -s) $(uname -m))..."
{
  echo "# Vesper RustCore Host Benchmark Run"
  echo "# Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "# Host: $(uname -s) $(uname -m) $(uname -r)"
  echo "# Rustc: $(rustc --version)"
  echo "# Note: Linux host benchmark ONLY — physical iPhone 11 Pro (A13 Bionic) is NOT TESTED."
  echo ""
  cargo run --manifest-path "${MANIFEST}" -p vesper-benchmarks --release
} | tee "${OUT_TXT}"

echo "Saved benchmark output to ${OUT_TXT}"
