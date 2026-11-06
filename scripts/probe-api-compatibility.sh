#!/usr/bin/env bash
set -euo pipefail
readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"
if [[ "${1:-}" != --run ]]; then
  mkdir -p .build/api-compatibility
  probe_run="$(mktemp -d .build/api-compatibility/run.XXXXXX)"
  cp -R Probes/APICompatibility "${probe_run}/package"
  echo "Probe artifacts: ${probe_run}"
  exec scripts/run-linux.sh bash scripts/probe-api-compatibility.sh --run "${probe_run}"
fi
readonly PROBE_RUN="$2"
readonly PROBE_PACKAGE="${PROBE_RUN}/package"
readonly PROBE_SCRATCH="${PROBE_RUN}/build"
# Keep the two user inputs comparable: only the import and annotation differ.
sed -e 's/import GanglineDifferentiation$/import Gangline/' -e '/^@Reify$/d' \
  "${PROBE_PACKAGE}/Fixture/ReifiedKernel.swift.txt" > "${PROBE_RUN}/normalized-input.swift"
cmp "${PROBE_RUN}/normalized-input.swift" "${PROBE_PACKAGE}/Fixture/Kernel.swift.txt"
export GANGLINE_PATH="${GANGLINE_PATH:-${ROOT_DIR}/../swift-gangline}"
swift --version
cp "${PROBE_PACKAGE}/Fixture/Signatures.swift.txt" "${PROBE_PACKAGE}/Sources/Original/Signatures.swift"
sed 's/import Gangline$/import GanglineDifferentiation/' "${PROBE_PACKAGE}/Fixture/Signatures.swift.txt" \
  > "${PROBE_PACKAGE}/Sources/Declaration/Signatures.swift"
readonly HOST_LIB="${SWIFT_HOST_LIB:-/usr/lib/swift/host}"
swiftc -O -emit-module -emit-library -module-name SyntaxSupport -I "${HOST_LIB}" -L "${HOST_LIB}" \
  -Xlinker -rpath -Xlinker "${HOST_LIB}" "${PROBE_PACKAGE}/Sources/SyntaxSupport/Instrument.swift" \
  -emit-module-path "${PROBE_RUN}/SyntaxSupport.swiftmodule" -o "${PROBE_RUN}/libSyntaxSupport.so"
swiftc -O -I "${HOST_LIB}" -L "${HOST_LIB}" -Xlinker -rpath -Xlinker "${HOST_LIB}" \
  -I "${PROBE_RUN}" -L "${PROBE_RUN}" -lSyntaxSupport -Xlinker -rpath -Xlinker "${ROOT_DIR}/${PROBE_RUN}" \
  "${PROBE_PACKAGE}/Sources/SourceInstrumenter/main.swift" -o "${PROBE_RUN}/instrument"
"${PROBE_RUN}/instrument" "${PROBE_PACKAGE}/Fixture/Kernel.swift.txt" \
  "${PROBE_PACKAGE}/Sources/Declaration/Kernel.swift" Declaration
"${PROBE_RUN}/instrument" "${PROBE_PACKAGE}/Fixture/Kernel.swift.txt" \
  "${PROBE_PACKAGE}/Sources/Original/Kernel.swift" Check
swift build -c release --package-path "${PROBE_PACKAGE}" --scratch-path "${PROBE_SCRATCH}" \
  --product Check 2>&1 | tee "${PROBE_RUN}/build.log"
"${PROBE_SCRATCH}/release/Check"
cp "${PROBE_PACKAGE}/Sources/Declaration/Kernel.swift" "${PROBE_RUN}/source-declaration.swift"
readonly GENERATED="$(find "${PROBE_SCRATCH}/plugins/outputs" -name Generated.swift -type f)"
cp "${GENERATED}" "${PROBE_RUN}/source-generated.swift"
# The checked-in output is a review aid; validate it against actual emission.
# Command substitution ignores the final newline absent from emitted files.
test "$(cat "${GENERATED}")" = "$(cat "${PROBE_PACKAGE}/Fixture/ExpectedGenerated.swift.txt")"
# The macro path needs only an import change and a function annotation; no
# invocation of the source instrumenter. Start a clean build to test host staging.
cp "${PROBE_PACKAGE}/Fixture/ReifiedKernel.swift.txt" "${PROBE_PACKAGE}/Sources/Declaration/Kernel.swift"
MACRO_CAPTURE=1 swift build -c release --package-path "${PROBE_PACKAGE}" --scratch-path "${PROBE_RUN}/macro-build" \
  --product Check 2>&1 | tee "${PROBE_RUN}/macro-build.log"
"${PROBE_RUN}/macro-build/release/Check"
readonly MACRO_GENERATED="$(find "${PROBE_RUN}/macro-build/plugins/outputs" -name Generated.swift -type f)"
cmp "${MACRO_GENERATED}" "${PROBE_RUN}/source-generated.swift"
cp "${PROBE_PACKAGE}/Sources/Declaration/Kernel.swift" "${PROBE_RUN}/macro-baseline.swift"
# Edit the annotated source directly. No preparatory source tool is invoked.
sed -i 's/\$0 \* scale/\$0 * (scale + 1)/' "${PROBE_PACKAGE}/Sources/Declaration/Kernel.swift"
MACRO_CAPTURE=1 swift build -c release --package-path "${PROBE_PACKAGE}" --scratch-path "${PROBE_RUN}/macro-build" \
  --product Check 2>&1 | tee "${PROBE_RUN}/macro-edit.log"
grep -Fq 'scale + 1' "${MACRO_GENERATED}"
"${PROBE_RUN}/macro-build/release/Check" 1
cp "${PROBE_RUN}/macro-baseline.swift" "${PROBE_PACKAGE}/Sources/Declaration/Kernel.swift"
# Import-only source still compiles and captures, but emission must reject missing
# scalar metadata rather than silently interpreting closures at runtime.
sed 's/import Gangline$/import GanglineDifferentiation/' "${PROBE_PACKAGE}/Fixture/Kernel.swift.txt" \
  > "${PROBE_PACKAGE}/Sources/Declaration/Kernel.swift"
# Only metadata for the generator entry point, not instrumentation of the kernel.
grep '^public let emittedHeader\|^public let instrumentedCalls' \
  "${PROBE_RUN}/source-declaration.swift" >> "${PROBE_PACKAGE}/Sources/Declaration/Kernel.swift"
if swift build -c release --package-path "${PROBE_PACKAGE}" --scratch-path "${PROBE_SCRATCH}" \
  --product Check > "${PROBE_RUN}/missing-metadata.log" 2>&1; then
  echo 'error: import-only capture unexpectedly emitted scalar code' >&2; exit 1
fi
grep -Fq 'missing scalar syntax' "${PROBE_RUN}/missing-metadata.log"
cp "${PROBE_RUN}/macro-baseline.swift" "${PROBE_PACKAGE}/Sources/Declaration/Kernel.swift"
# The same unsupported constructs must fail through both syntax entry points.
reject_fixture() {
  local label="$1" message="$2" fixture="${PROBE_RUN}/$1.swift.txt"
  if "${PROBE_RUN}/instrument" "${fixture}" "${PROBE_RUN}/rejected.swift" Declaration \
    > "${PROBE_RUN}/${label}-source.log" 2>&1; then
    echo "error: source path accepted ${label}" >&2; exit 1
  fi
  grep -Fq "${message}" "${PROBE_RUN}/${label}-source.log"
  sed -e 's/import Gangline$/import GanglineDifferentiation/' \
    -e 's/public func kernel/@Reify\npublic func kernel/' "${fixture}" \
    > "${PROBE_PACKAGE}/Sources/Declaration/Kernel.swift"
  if MACRO_CAPTURE=1 swift build -c release --package-path "${PROBE_PACKAGE}" --scratch-path "${PROBE_RUN}/macro-build" \
    --product Check > "${PROBE_RUN}/${label}-macro.log" 2>&1; then
    echo "error: macro path accepted ${label}" >&2; exit 1
  fi
  grep -Fq "${message}" "${PROBE_RUN}/${label}-macro.log"
}
sed 's/let source = Pull(shape: shape, from: input)/let source = Pull(shape: shape) { (_: Index<1>) in 1.0 }/' \
  "${PROBE_PACKAGE}/Fixture/Kernel.swift.txt" > "${PROBE_RUN}/raw-endpoint.swift.txt"
reject_fixture raw-endpoint 'raw Pull/Push closure requires explicit effect'
sed 's/\$0 \* scale/\$0 * scale + input[0]/' "${PROBE_PACKAGE}/Fixture/Kernel.swift.txt" \
  > "${PROBE_RUN}/hidden-read.swift.txt"
reject_fixture hidden-read 'scalar/routing closure reads a raw endpoint'
sed 's/let shape = Shape<1>(\[4\])/let shape = Shape<1>([4]); let bias = scale + 1/' \
  "${PROBE_PACKAGE}/Fixture/Kernel.swift.txt" > "${PROBE_RUN}/local-capture.swift.txt"
reject_fixture local-capture 'unsupported local binding'
cp "${PROBE_RUN}/macro-baseline.swift" "${PROBE_PACKAGE}/Sources/Declaration/Kernel.swift"
MACRO_CAPTURE=1 swift build -c release --package-path "${PROBE_PACKAGE}" --scratch-path "${PROBE_RUN}/macro-build" \
  --product Check > "${PROBE_RUN}/repaired.log" 2>&1
"${PROBE_RUN}/macro-build/release/Check"
cmp "${MACRO_GENERATED}" "${PROBE_RUN}/source-generated.swift"
if nm "${PROBE_RUN}/macro-build/release/Check" | grep -E 'GanglineDifferentiation|Declaration|CaptureMacros|SyntaxSupport' \
  > "${PROBE_RUN}/unexpected-capture-symbols.log"; then
  echo 'error: capture implementation leaked into numerical binary' >&2; exit 1
fi
echo 'PASS: source and macro rejection gates, repair, and numerical binary separation'
echo "Generated source:"
find "${PROBE_RUN}/macro-build/plugins/outputs" -name Generated.swift
