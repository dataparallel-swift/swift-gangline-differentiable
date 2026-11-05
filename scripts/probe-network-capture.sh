#!/usr/bin/env bash
set -euo pipefail
readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"
python3 Probes/NetworkCapture/probe.py --output .build/network-capture/package
exec scripts/run-linux.sh swift run --configuration release \
  --package-path .build/network-capture/package \
  --scratch-path .build/network-capture/swift NetworkCaptureGenerated
