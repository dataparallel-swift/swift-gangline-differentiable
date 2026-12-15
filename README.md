# Automatic Differentiation for Gangline

This Swift research project explores how to differentiate programs built with
[Gangline](https://github.com/dataparallel-swift/swift-gangline). You can inspect
a handwritten representation of a kernel and generate Swift code for its
original computation, called the primal. Automatic derivative generation is
still under development.

## Try it

On Linux with Swift 6.3.3, run these commands from the repository root. On macOS,
the same scripts use Podman. SwiftPM resolves Gangline 0.1.0 by default.

    scripts/test-linux.sh
    scripts/check-primal-emission.sh

The second command generates Swift functions in .build/emitted-primals, builds
them as a separate executable and checks the results. Follow the [walkthrough](docs/PRIMAL-EMISSION.md)
to see the Swift code alongside its intermediate representation.

## Examples

- The [shared nonlinear producer](docs/SHARED-PRODUCER-SPLIT.md) computes a value
  once per input and uses it in two reductions. Its handwritten reverse pass
  shows how the two uses contribute to one gradient.
- [Write thrice](docs/WRITE-THRICE-FIXTURE.md) overwrites a buffer, adds values at
  routed indices, then adds a dense input. It demonstrates how repeated writes
  affect a reverse pass.

## Contributing

See the [development guide](docs/DEVELOPMENT.md) for tool setup, checks and
the local Gangline override. The [IR guide](docs/CORE-IR.md) describes the
experimental Swift API. See [Contributing](CONTRIBUTING.md) to report bugs or
propose changes.

Available under the [Apache License 2.0](LICENSE).
