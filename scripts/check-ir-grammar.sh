#!/usr/bin/env bash

set -euo pipefail

readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ "$(uname -s)" != "Linux" ]]; then
  exec "${ROOT_DIR}/scripts/run-linux.sh" scripts/check-ir-grammar.sh "$@"
fi
cd "${ROOT_DIR}"

readonly CONFIGURATION="${SWIFT_BUILD_CONFIGURATION:-release}"
readonly SCRATCH="${SWIFT_SCRATCH_PATH:-${ROOT_DIR}/.build/linux/${CONFIGURATION}}"
swift build --configuration "${CONFIGURATION}" --scratch-path "${SCRATCH}" --target GanglineIR
readonly BIN_PATH="$(swift build --configuration "${CONFIGURATION}" --scratch-path "${SCRATCH}" --show-bin-path)"
readonly SHIMS_DIR="${SCRATCH}/checkouts/swift-syntax/Sources/_SwiftSyntaxCShims/include"
readonly TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TEMP_DIR}"' EXIT

check_count=0
for fixture in Tests/GanglineIRTypecheckFixtures/*.swift.txt; do
  cp "${fixture}" "${TEMP_DIR}/Fixture.swift"
  if [[ "${fixture}" == *Valid.swift.txt ]]; then
    swiftc -swift-version 6 -typecheck -I "${BIN_PATH}/Modules" -I "${SHIMS_DIR}" "${TEMP_DIR}/Fixture.swift"
  else
    if swiftc -swift-version 6 -typecheck -I "${BIN_PATH}/Modules" -I "${SHIMS_DIR}" "${TEMP_DIR}/Fixture.swift" >"${TEMP_DIR}/diagnostics" 2>&1; then
      echo "error: invalid grammar compiled: ${fixture}" >&2
      exit 1
    fi
    expected="$(sed -n 's|^// expected-error: ||p' "${fixture}")"
    if [[ -z "${expected}" ]] || ! grep -Fq "${expected}" "${TEMP_DIR}/diagnostics"; then
      echo "error: unexpected diagnostic for ${fixture}" >&2
      cat "${TEMP_DIR}/diagnostics" >&2
      exit 1
    fi
  fi
  check_count=$((check_count + 1))
done
printf 'IR grammar checks passed: %s compile fixtures\n' "${check_count}"
