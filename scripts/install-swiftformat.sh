#!/usr/bin/env bash

set -euo pipefail

readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$(<"${ROOT_DIR}/.swiftformat-version")"
readonly VERSION
REVISION="$(<"${ROOT_DIR}/.swiftformat-revision")"
readonly REVISION
readonly TOOL_DIR="${ROOT_DIR}/.build/tools/swiftformat-${VERSION}-$(uname -s)-$(uname -m)"

if [[ ! -d "${TOOL_DIR}" ]]; then
  mkdir -p "$(dirname "${TOOL_DIR}")"
  git clone --depth 1 --branch "${VERSION}" \
    https://github.com/nicklockwood/SwiftFormat.git "${TOOL_DIR}"
fi

actual_revision="$(git -C "${TOOL_DIR}" rev-parse HEAD)"
if [[ "${actual_revision}" != "${REVISION}" ]]; then
  echo "error: SwiftFormat ${VERSION} checkout does not match pinned revision ${REVISION}" >&2
  exit 1
fi
checkout_status="$(git -C "${TOOL_DIR}" status --porcelain --untracked-files=all)"
if [[ -n "${checkout_status}" ]]; then
  echo "error: SwiftFormat checkout has local changes: ${TOOL_DIR}" >&2
  exit 1
fi

swift build --package-path "${TOOL_DIR}" --configuration release --product swiftformat
test "$("${TOOL_DIR}/.build/release/swiftformat" --version)" = "${VERSION}"
printf 'Installed SwiftFormat %s for scripts/format.sh\n' "${VERSION}"
