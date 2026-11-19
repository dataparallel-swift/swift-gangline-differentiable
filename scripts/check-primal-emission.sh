#!/usr/bin/env bash
set -euo pipefail

readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ "$(uname -s)" != "Linux" ]]; then
  exec "${ROOT_DIR}/scripts/run-linux.sh" scripts/check-primal-emission.sh "$@"
fi
cd "${ROOT_DIR}"
readonly DEPENDENCY="${GANGLINE_PATH:-../swift-gangline}"
readonly OUTPUT="${ROOT_DIR}/.build/emitted-primals"
revision="$(git -C "${DEPENDENCY}" rev-parse HEAD)"
if [[ -n "$(git -C "${DEPENDENCY}" status --porcelain)" ]]; then
  revision="${revision} (dirty working tree)"
fi
export GANGLINE_EMITTED_REVISION="${revision}"
export GANGLINE_EMITTED_DIRECTORY="${OUTPUT}/Sources/PrimalChecks"
printf 'Validating emitted primals against upstream %s\n' "${revision}"
scripts/test-linux.sh --filter swiftEmissionInspectionFixtures
swift run --package-path "${OUTPUT}" --configuration release PrimalChecks
