#!/usr/bin/env bash
set -euo pipefail
readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ "$(uname -s)" != "Linux" ]]; then
  exec "${ROOT_DIR}/scripts/run-linux.sh" scripts/probe-reduction.sh
fi
cd "${ROOT_DIR}"
swift build -c release --scratch-path .build/linux/release --product ReductionProbe >&2
swift build -c release --scratch-path .build/linux/release --product UpstreamSplitBenchmark >&2
readonly BIN_PATH="$(swift build -c release --scratch-path .build/linux/release --show-bin-path)"
mkdir -p .build/reduction-probe
"${BIN_PATH}/ReductionProbe" > .build/reduction-probe/timings.jsonl
clang -std=c11 -O2 -shared -fPIC scripts/split-allocation-interposer.c \
  -o .build/reduction-probe/liballocation-audit.so
LD_PRELOAD="${ROOT_DIR}/.build/reduction-probe/liballocation-audit.so" \
  "${BIN_PATH}/UpstreamSplitBenchmark" --audit-control >&2
LD_PRELOAD="${ROOT_DIR}/.build/reduction-probe/liballocation-audit.so" \
  "${BIN_PATH}/ReductionProbe" > .build/reduction-probe/allocations.jsonl
echo 'Samples: .build/reduction-probe/{timings,allocations}.jsonl' >&2
