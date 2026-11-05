#!/usr/bin/env bash
set -euo pipefail
readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"
if [[ "${1:-}" != --run ]]; then
  mkdir -p .build/build-plugin
  probe_run="$(mktemp -d .build/build-plugin/run.XXXXXX)"
  cp -R Probes/BuildPlugin "${probe_run}/package"
  echo "Probe artifacts: ${probe_run}"
  exec scripts/run-linux.sh bash scripts/probe-build-plugin.sh --run "${probe_run}"
fi
readonly PROBE_RUN="$2"
readonly PROBE_PACKAGE="${PROBE_RUN}/package"
readonly PROBE_SCRATCH="${PROBE_RUN}/build"
# run-linux supplies this for the read-only container mount; native Linux needs
# an absolute path because this isolated copy is deeper than the tracked package.
export GANGLINE_PATH="${GANGLINE_PATH:-${ROOT_DIR}/../swift-gangline}"

build() {
  swift build --configuration release --package-path "${PROBE_PACKAGE}" \
    --scratch-path "${PROBE_SCRATCH}" --product PluginNumerical 2>&1 | tee "${PROBE_RUN}/$1.log"
}
ran() { grep -Fq 'GANGLINE_GENERATOR_RAN:' "${PROBE_RUN}/$1.log"; }
run_numerical() { "${PROBE_SCRATCH}/release/PluginNumerical" "$1"; }

swift --version
build clean
ran clean
run_numerical 2
readonly GENERATED="$(find "${PROBE_SCRATCH}/plugins/outputs" -name GeneratedKernel.swift -type f)"
test -f "${GENERATED}"
cp "${GENERATED}" "${PROBE_RUN}/baseline.swift"
# SwiftPM 6.3.3 can replan/relink tools once after a clean build. Record that
# settling pass, then require a genuinely quiet build rather than hiding it.
build unchanged-first
if ran unchanged-first; then echo 'observation: first unchanged build reran generator'; fi
build unchanged-stable
if ran unchanged-stable; then echo 'error: stable unchanged build reran generator' >&2; exit 1; fi
cmp "${GENERATED}" "${PROBE_RUN}/baseline.swift"

# Only edit the disposable package, never the tracked declaration/provider.
sed -i 's/early.map(twice)/early.map(triple)/' \
  "${PROBE_PACKAGE}/Sources/ProgramDeclaration/Program.swift"
build declaration-change
ran declaration-change
grep -Fq 'ScalarFunctions.triple($0)' "${GENERATED}"
run_numerical 3

# A provider body edit need not change graph topology or emitted call spelling,
# but the generator command and the numerical module must see the changed input.
sed -i 's/x \* 3/x * 4/' "${PROBE_PACKAGE}/Sources/KernelSupport/Scalars.swift"
build provider-change
ran provider-change
run_numerical 4
build provider-unchanged-first
if ran provider-unchanged-first; then echo 'observation: first provider no-op reran generator'; fi
build provider-unchanged-stable
if ran provider-unchanged-stable; then echo 'error: provider no-op reran generator' >&2; exit 1; fi

sed -i 's/shared.gather(\[2, 0, 2, 1\])/shared.gather([99, 0, 2, 1])/' \
  "${PROBE_PACKAGE}/Sources/ProgramDeclaration/Program.swift"
if build invalid; then echo 'error: invalid route compiled' >&2; exit 1; fi
grep -Fq 'gather route out of bounds' "${PROBE_RUN}/invalid.log"
sed -i 's/shared.gather(\[99, 0, 2, 1\])/shared.gather([2, 0, 2, 1])/' \
  "${PROBE_PACKAGE}/Sources/ProgramDeclaration/Program.swift"
build repaired
ran repaired
run_numerical 4
# Capture modules belong to the host tool, not the numerical binary.
if nm "${PROBE_SCRATCH}/release/PluginNumerical" | grep -E 'GanglineDifferentiation|ProgramDeclaration|KernelGenerator' \
  > "${PROBE_RUN}/unexpected-capture-symbols.log"; then
  echo 'error: capture modules leaked into numerical executable' >&2
  exit 1
fi
echo "Build-plugin checks passed: clean, no-op, declaration/provider edits, invalid input and repair."
echo "Generated source: ${GENERATED}"
