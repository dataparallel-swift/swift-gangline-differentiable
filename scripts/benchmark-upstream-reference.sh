#!/usr/bin/env bash
set -euo pipefail
readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
allocations=0
for option in "$@"; do
  case "${option}" in
    --swift-ad) export GANGLINE_SWIFT_AD_CONTROLS=1 ;;
    --allocations) allocations=1 ;;
    *) echo "Usage: $0 [--swift-ad] [--allocations]" >&2; exit 2 ;;
  esac
done
if [[ "$(uname -s)" != "Linux" ]]; then
  exec "${ROOT_DIR}/scripts/run-linux.sh" scripts/benchmark-upstream-reference.sh "$@"
fi
cd "${ROOT_DIR}"
swift build -c release --scratch-path .build/linux/release --product UpstreamSplitBenchmark >&2
if [[ "${GANGLINE_SWIFT_AD_CONTROLS:-0}" == "1" ]]; then
  swift build -c release --scratch-path .build/linux/release --product SwiftADControlBenchmark >&2
fi
readonly BIN_PATH="$(swift build -c release --scratch-path .build/linux/release --show-bin-path)"
if [[ "${allocations}" == "1" ]]; then
  mkdir -p .build/upstream-reference
  clang -std=c11 -O2 -shared -fPIC scripts/split-allocation-interposer.c \
    -o .build/upstream-reference/liballocation-audit.so
  export LD_PRELOAD="${ROOT_DIR}/.build/upstream-reference/liballocation-audit.so"
  "${BIN_PATH}/UpstreamSplitBenchmark" --audit-control >&2
fi
mkdir -p .build/upstream-reference
if [[ "${allocations}" == "1" ]]; then
  result_path=.build/upstream-reference/allocations.jsonl
else
  result_path=.build/upstream-reference/timings.jsonl
fi
: > "${result_path}"
for count in 64 1024 16384 65536; do
  for round in 0 1; do
    "${BIN_PATH}/UpstreamSplitBenchmark" "${count}" 21 "${round}" | tee -a "${result_path}"
  done
done
# Bound the loop-AD control until its allocation/scaling behavior is established.
if [[ "${GANGLINE_SWIFT_AD_CONTROLS:-0}" == "1" ]]; then
  for count in 64 256 1024; do
    for round in 0 1; do
      "${BIN_PATH}/SwiftADControlBenchmark" "${count}" 21 "${round}" | tee -a "${result_path}"
    done
  done
fi

echo "Samples: ${result_path}" >&2
