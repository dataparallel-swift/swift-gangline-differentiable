#!/usr/bin/env bash
set -euo pipefail

readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ "$(uname -s)" != "Linux" ]]; then
  exec "${ROOT_DIR}/scripts/run-linux.sh" scripts/check-primal-emission.sh "$@"
fi
cd "${ROOT_DIR}"
readonly OUTPUT="${ROOT_DIR}/.build/emitted-primals"
revision="Gangline 0.1.0"
if [[ -n "${GANGLINE_PATH:-}" ]]; then
  revision="$(git -C "${GANGLINE_PATH}" rev-parse HEAD 2>/dev/null || echo 'local checkout without Git metadata')"
  if [[ -n "$(git -C "${GANGLINE_PATH}" status --porcelain 2>/dev/null)" ]]; then
    revision="${revision} (dirty working tree)"
  fi
fi
export GANGLINE_EMITTED_REVISION="${revision}"
export GANGLINE_EMITTED_DIRECTORY="${OUTPUT}/Sources/PrimalChecks"
printf 'Validating emitted primals against upstream %s\n' "${revision}"
scripts/test-linux.sh --filter swiftEmissionInspectionFixtures
swift run --package-path "${OUTPUT}" --configuration release PrimalChecks
