#!/usr/bin/env bash

set -euo pipefail

readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

readonly VERSION="$(<"${ROOT_DIR}/.swiftlint-version")"
readonly LOCAL_TOOL="${ROOT_DIR}/.build/tools/swiftlint-${VERSION}-$(uname -s)-$(uname -m)/swiftlint"
if [[ -x "${LOCAL_TOOL}" ]]; then
  linter="${LOCAL_TOOL}"
else
  linter=swiftlint
fi

if ! command -v "${linter}" >/dev/null 2>&1 || [[ "$("${linter}" version)" != "${VERSION}" ]]; then
  echo "error: SwiftLint ${VERSION} required; run scripts/install-swiftlint.sh" >&2
  exit 1
fi

paths=("${ROOT_DIR}/Package.swift")
for directory in Sources Tests Benchmarks; do
  if [[ -d "${ROOT_DIR}/${directory}" ]]; then
    paths+=("${ROOT_DIR}/${directory}")
  fi
done

"${linter}" lint --config "${ROOT_DIR}/.swiftlint.yml" --strict --no-cache --quiet "${paths[@]}" "$@"
