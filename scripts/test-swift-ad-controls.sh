#!/usr/bin/env bash
set -euo pipefail
readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export GANGLINE_SWIFT_AD_CONTROLS=1
exec "${ROOT_DIR}/scripts/test-linux.sh" "$@"
