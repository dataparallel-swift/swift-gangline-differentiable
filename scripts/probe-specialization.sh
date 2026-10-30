#!/usr/bin/env bash
set -euo pipefail
readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ "$(uname -s)" != "Linux" ]]; then
  exec "${ROOT_DIR}/scripts/run-linux.sh" scripts/probe-specialization.sh
fi
cd "${ROOT_DIR}"
swift build -c release --scratch-path .build/linux/release --product SpecializationProbe >&2
swift build -c release --scratch-path .build/linux/release --product UpstreamSplitBenchmark >&2
readonly BIN_PATH="$(swift build -c release --scratch-path .build/linux/release --show-bin-path)"
mkdir -p .build/specialization-probe
"${BIN_PATH}/SpecializationProbe" > .build/specialization-probe/timings.jsonl
clang -std=c11 -O2 -shared -fPIC scripts/split-allocation-interposer.c \
  -o .build/specialization-probe/liballocation-audit.so
LD_PRELOAD="${ROOT_DIR}/.build/specialization-probe/liballocation-audit.so" \
  "${BIN_PATH}/UpstreamSplitBenchmark" --audit-control >&2
LD_PRELOAD="${ROOT_DIR}/.build/specialization-probe/liballocation-audit.so" \
  "${BIN_PATH}/SpecializationProbe" > .build/specialization-probe/allocations.jsonl
swiftc -O -swift-version 6 -whole-module-optimization -emit-ir -module-name SpecializationProbe -I "${BIN_PATH}/Modules" \
  Benchmarks/SpecializationProbe/main.swift -o .build/specialization-probe/probe.ll
swiftc -O -swift-version 6 -whole-module-optimization -parse-as-library -emit-ir \
  -module-name UpstreamSplitReference -I "${BIN_PATH}/Modules" \
  Benchmarks/Reference/*.swift -o .build/specialization-probe/full-reference.ll
echo 'Samples and optimized IR: .build/specialization-probe/' >&2
