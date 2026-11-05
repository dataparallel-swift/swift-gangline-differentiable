#!/usr/bin/env bash
set -euo pipefail
readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"
readonly ARTIFACT_DIR=.build/swift-frontend
case "${1:-all}" in
  all)
    scripts/run-linux.sh bash scripts/probe-swift-frontend.sh --capture
    python3 Probes/SwiftFrontend/lower.py "${ARTIFACT_DIR}"
    exec scripts/run-linux.sh bash scripts/probe-swift-frontend.sh --execute
    ;;
  --capture)
    mkdir -p "${ARTIFACT_DIR}"
    swift --version
    swiftc -swift-version 6 -O Probes/SwiftFrontend/Frontends.swift \
      Probes/SwiftFrontend/Scalars.swift Probes/SwiftFrontend/main.swift \
      -o "${ARTIFACT_DIR}/capture"
    for mode in typed builder handles; do
      "${ARTIFACT_DIR}/capture" "${mode}" > "${ARTIFACT_DIR}/${mode}.json"
    done
    cp Probes/SwiftFrontend/InvalidMap.swift.txt "${ARTIFACT_DIR}/InvalidMap.swift"
    if swiftc -swift-version 6 -typecheck Probes/SwiftFrontend/Frontends.swift \
      Probes/SwiftFrontend/Scalars.swift "${ARTIFACT_DIR}/InvalidMap.swift" \
      > "${ARTIFACT_DIR}/invalid-map.log" 2>&1; then
      echo 'error: generator was accepted as an element map' >&2
      exit 1
    fi
    # The Swift image has neither Python nor ripgrep. Host Python runs lowering.
    grep -Fq "cannot convert value of type 'IndexFunction' to expected argument type 'UnaryFunction'" \
      "${ARTIFACT_DIR}/invalid-map.log"
    ;;
  --execute)
    for mode in typed builder handles; do
      swift run --configuration release --package-path "${ARTIFACT_DIR}/${mode}" \
        --scratch-path "${ARTIFACT_DIR}/build-${mode}" NetworkCaptureGenerated
    done
    ;;
  *) echo 'Usage: scripts/probe-swift-frontend.sh' >&2; exit 2 ;;
esac
