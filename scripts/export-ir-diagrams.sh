#!/usr/bin/env bash

set -euo pipefail

readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"
"${ROOT_DIR}/scripts/run-linux.sh" env \
  GANGLINE_IR_DIAGRAM_DIRECTORY=.build/ir-diagrams \
  scripts/test-linux.sh --filter 'mermaidInspectionFixtures|SSAInspectionFixtures'
printf 'Exported source IR diagrams and source/SSA text dumps to .build/ir-diagrams/\n'
