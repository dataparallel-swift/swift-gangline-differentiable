# Development dependencies and validation

## Local dependency setup

`Package.swift` uses `GANGLINE_PATH`, defaulting to `../swift-gangline`. The source
must provide `reduceTree`, `reduceChunks`, Gangline and GanglineSequential.
Check revision and dirty state before comparing results:

```sh
git -C ../swift-gangline rev-parse HEAD
git -C ../swift-gangline status --short
GANGLINE_PATH=/path/to/swift-gangline scripts/test-linux.sh
```

## Linux and macOS

Linux in `docker.io/library/swift:6.3.3-noble` is authoritative. On macOS, start
Podman if needed. The runner mounts this repository writable at `/workspace` and
Gangline read-only at `/dependencies/swift-gangline`, translating the override
accordingly. Relative host overrides resolve from this repository. Native Linux
runs commands directly rather than installing a container compiler.

```sh
scripts/run-linux.sh swift --version
scripts/build-linux.sh
scripts/test-linux.sh
scripts/preflight.sh
python3 scripts/check-research-docs.py
```

Native macOS validation is also supported:

```sh
swift test -c release --scratch-path .build/macos/release
```

Record the native compiler version; native success does not replace Linux checks.
SwiftFormat/SwiftLint versions must match their repository pin files. Preflight
also needs Bash, Git and ripgrep. There is no DocC build while no public API exists.

## Benchmark and optional control commands

The [benchmark guide](BENCHMARK-REFERENCE.md) owns reproduction commands,
measurement boundaries, source layout and artifact locations. Linux scripts build
release products before sampling. Do not collect timings concurrently with builds.

For optional Swift AD controls, supply `../../swift-differentiation` or
`SWIFT_DIFFERENTIATION_PATH`. The wrapper sets the manifest flag and mounts the
extra dependency read-only on macOS:

```sh
scripts/test-swift-ad-controls.sh
scripts/benchmark-upstream-reference.sh --swift-ad
```
