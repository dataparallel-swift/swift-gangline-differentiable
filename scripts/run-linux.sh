#!/usr/bin/env bash

set -euo pipefail

readonly ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

usage() {
  cat <<'EOF'
Usage: scripts/run-linux.sh [options] [--] <command> [args...]

Runs directly on Linux, or in a Noble Swift container on macOS.
Options must precede the command. Existing environment overrides still work.

  --swift VERSION         Select swift:VERSION-noble (container only).
  --image IMAGE           Select a container image (container only).
  --configuration CONFIG  Set SWIFT_BUILD_CONFIGURATION (debug or release).
  --scratch-path PATH     Set SWIFT_SCRATCH_PATH, relative to the repo if not absolute.
  --log PATH              Tee combined output to a host file; preserve exit status.
  --help                  Show this help.

On native Linux, --swift/--image do not install or switch the host toolchain.
On macOS, GANGLINE_PATH (default ../swift-gangline) is mounted read-only when
present and translated to its container path. Other commands can run without it.
EOF
}

log_path=
while [[ $# -gt 0 ]]; do
  case "$1" in
    --swift|--image|--configuration|--scratch-path|--log)
      if [[ $# -lt 2 || -z "$2" || "$2" == --* ]]; then
        echo "error: $1 requires a value" >&2
        exit 2
      fi
      case "$1" in
        --swift) export SWIFT_IMAGE="docker.io/library/swift:$2-noble" ;;
        --image) export SWIFT_IMAGE="$2" ;;
        --configuration)
          case "$2" in debug|release) ;; *) echo "error: configuration must be debug or release" >&2; exit 2 ;; esac
          export SWIFT_BUILD_CONFIGURATION="$2"
          ;;
        --scratch-path) export SWIFT_SCRATCH_PATH="$2" ;;
        --log) log_path="$2" ;;
      esac
      shift 2
      ;;
    --help) usage; exit 0 ;;
    --) shift; break ;;
    -*) echo "error: unknown runner option '$1'" >&2; exit 2 ;;
    *) break ;;
  esac
done
if [[ $# -eq 0 ]]; then usage >&2; exit 2; fi

cd "${ROOT_DIR}"
if [[ -n "${log_path}" ]]; then
  mkdir -p "$(dirname "${log_path}")"
  # Re-enter without --log so the actual command and tee both retain pipefail.
  bash "${ROOT_DIR}/scripts/run-linux.sh" -- "$@" 2>&1 | tee "${log_path}"
  exit $?
fi
case "$(uname -s)" in
  Linux) exec "$@" ;;
  Darwin) ;;
  *)
    echo "error: run-linux.sh supports only Linux and macOS hosts" >&2
    exit 1
    ;;
esac

readonly SWIFT_IMAGE="${SWIFT_IMAGE:-docker.io/library/swift:6.3.3-noble}"
container_args=(
  run --rm
  --hostname "${CONTAINER_HOSTNAME:-swift-gangline-builder}"
  --volume "${ROOT_DIR}:/workspace"
  --workdir /workspace
)
gangline_host_path="${GANGLINE_PATH:-${ROOT_DIR}/../swift-gangline}"
if [[ "${gangline_host_path}" != /* ]]; then
  gangline_host_path="${ROOT_DIR}/${gangline_host_path}"
fi
if [[ -f "${gangline_host_path}/Package.swift" ]]; then
  gangline_host_path="$(cd "${gangline_host_path}" && pwd -P)"
  container_args+=(
    --volume "${gangline_host_path}:/dependencies/swift-gangline:ro"
    --env GANGLINE_PATH=/dependencies/swift-gangline
  )
elif [[ -n "${GANGLINE_PATH:-}" ]]; then
  echo "error: GANGLINE_PATH must contain a Package.swift: ${gangline_host_path}" >&2
  exit 2
fi
if [[ "${GANGLINE_SWIFT_AD_CONTROLS:-0}" == "1" ]]; then
  differentiation_host_path="${SWIFT_DIFFERENTIATION_PATH:-${ROOT_DIR}/../../swift-differentiation}"
  if [[ "${differentiation_host_path}" != /* ]]; then
    differentiation_host_path="${ROOT_DIR}/${differentiation_host_path}"
  fi
  if [[ ! -f "${differentiation_host_path}/Package.swift" ]]; then
    echo "error: Swift AD controls need SWIFT_DIFFERENTIATION_PATH with a Package.swift" >&2
    exit 2
  fi
  differentiation_host_path="$(cd "${differentiation_host_path}" && pwd -P)"
  container_args+=(
    --volume "${differentiation_host_path}:/dependencies/swift-differentiation:ro"
    --env SWIFT_DIFFERENTIATION_PATH=/dependencies/swift-differentiation
    --env GANGLINE_SWIFT_AD_CONTROLS=1
  )
fi
for name in \
  SWIFT_BUILD_CONFIGURATION SWIFT_SCRATCH_PATH \
  GANGLINE_TEST_SCRATCH_PATH GANGLINE_TSAN_SCRATCH_PATH \
  GANGLINE_ASAN_SCRATCH_PATH \
  GANGLINE_CODEGEN_SCRATCH_PATH GANGLINE_CONSUMER_SCRATCH_PATH \
  GANGLINE_BACKEND_CONFORMANCE_ITERATIONS ASAN_OPTIONS TSAN_OPTIONS; do
  if [[ -n "${!name:-}" ]]; then
    container_args+=(--env "${name}=${!name}")
  fi
done

exec podman "${container_args[@]}" \
  "${SWIFT_IMAGE}" \
  "$@"
