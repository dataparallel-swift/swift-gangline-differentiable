# Benchmark reference and measurement notes

## What the package contains

All executable research lives under `Benchmarks/`:

| Path | Purpose |
| --- | --- |
| `Reference/GanglineProgram.swift` | Complete ordinary upstream Gangline primal, explicit residuals and seeded reverse using tree reductions |
| `Reference/ChunkedProgram.swift` | Same sample using 16-chunk reductions and smaller scratch |
| `Reference/SwiftTreeControl.swift`, `SwiftChunkControl.swift` | Explicit Swift loops matching each algorithm's grouping and accumulation order |
| `SharedNonlinear/main.swift` | Full primal, augmented-forward, reverse and combined-call timing driver |
| `SwiftADControls/Programs.swift` | Optional compiler-loop and library-assisted Swift AD comparisons |
| `SwiftAD/main.swift` | Timing driver for those optional controls |
| `ReductionProbe/main.swift` | Isolated tree/chunk, stored-producer, hybrid and loop comparisons |
| `SpecializationProbe/main.swift` | Array/buffer and visible/opaque producer ablations |
| `Support/Measurement.swift` | Temporary local timing/JSON/allocator-marker support |

The reference is a target for future emitted code, not a public package API.
Its source imports only Foundation and upstream Gangline products. The
[worked split](SHARED-PRODUCER-SPLIT.md) owns the equations, sharing, residuals
and reverse accumulation explanation. Tests independently check derivatives,
seeds, repeated/empty routes, shapes and snapshot safety. No dependency-only smoke
executable or runtime interpreter is needed to exercise these paths.

## Reproduce

From this repository, with a compatible local `../swift-gangline` checkout:

```sh
scripts/test-linux.sh
scripts/benchmark-upstream-reference.sh
scripts/benchmark-upstream-reference.sh --allocations
scripts/probe-reduction.sh
scripts/probe-specialization.sh
```

`GANGLINE_PATH=/path/to/checkout` overrides the dependency. On macOS, start Podman;
the scripts build release binaries in the Swift 6.3.3 Noble container with the
dependency mounted read-only. Linux runs directly. The checkout must include
`reduceChunks`. Consult [development setup](DEVELOPMENT.md) for tooling.

The optional Swift AD comparison additionally needs the local
`../../swift-differentiation` checkout, or `SWIFT_DIFFERENTIATION_PATH`:

```sh
scripts/test-swift-ad-controls.sh
scripts/benchmark-upstream-reference.sh --swift-ad
```

The manifest includes these extra targets/dependency only when the scripts set
`GANGLINE_SWIFT_AD_CONTROLS=1`. Tested library pin:
`4e1866f32819268bf46b49dbadb59a6901c3d5ff`. Its zip/reduce and repeated-scalar
support preserve active p. That pin has no gather primitive, so its gathered sum
remains a compiler-differentiated indexed loop. Compiler controls retain opaque
pullbacks and use left-fold sums; they are not storage/grouping-matched targets.

## Outputs and archival policy

Scripts write generated artifacts to ignored local directories:

```text
.build/upstream-reference/{timings,allocations}.jsonl
.build/reduction-probe/{timings,allocations}.jsonl
.build/specialization-probe/{timings,allocations}.jsonl
.build/specialization-probe/{probe,full-reference}.ll
```

Each script overwrites its respective outputs. Preserve a labelled local copy
before rerunning if needed; do not run builds or other measurements concurrently
with sampling. Raw data, IR and plots are artifacts, not maintained documentation.
Commit compact conclusions, method and source provenance rather than every run.

## Measurement boundaries and limits

The full-call driver uses three warmups, 21 individual-call samples per process
round and two rounds with reversed contender order. It separately measures primal,
augmented forward, reverse using that forward's residuals, and combined
value-and-gradient. Input/routing setup, validation and checksums are outside the
timers. Per-call shape checking and output/workspace allocation are included.
Standalone results remain alive through checks after timing; combined calls
include disposal of their internal residuals. These lifetime boundaries matter.

The isolated probes use ten warmups, 51 samples and three alternating-order
rounds. Reduction scratch is preallocated. The original probe deliberately keeps
runtime-selected stored Pull producers; the specialization probe constructs
Array or scoped-buffer producers inside each measured call and compares visible
and opaque adapters with matching loops. All results are checked outside timing.
The specialization script also emits optimized Swift 6 LLVM IR.

Timing and allocation runs are separate. The latter use a same-thread Linux glibc
interposer and a positive control (95 calls in the recorded runs). Counts exclude
unintercepted APIs/threads and do not measure physical peak memory or prove every
drain allocation-free. Never use instrumented elapsed times as ordinary timing.

## Recorded findings

October 29, 2026, release Swift 6.3.3, aarch64 Noble on a shared 16-core Apple
Podman VM, without affinity or a reserved host. M=N with repeated gather indices;
p=0.8 and output seeds (1.3,-0.4). Native Swift 6.2.1 checks establish correctness,
not native performance. Runtime and allocation observations below are Linux-only.

At N=65,536, median combined value-and-gradient times in microseconds:

| Implementation | Updated upstream, original adapter | Inline adapter run 1 | Inline adapter run 2 |
| --- | ---: | ---: | ---: |
| Tree | 1,514.87 | 702.14 | 694.77 |
| Matched tree loops | 647.16 | 655.44 | 648.96 |
| 16 chunks | 1,258.43 | 540.89 | 534.14 |
| Matched chunk loops | 555.98 | 588.64 | 557.89 |

Two independent runs put chunked execution in the matched-loop range. The small
apparent advantage is not a portable speedup claim. Tree retains about a 7% gap.
Whole-call allocation counts with visible adapters match loops at 2/2/4/6 for
primal/forward/reverse/combined. Before the inline hints they were 9/9/6/15.

The controlled 16-chunk stage experiment gives median us at N=65,536:

| Input | Array opaque | Array visible | Buffer opaque | Buffer visible | Loops |
| --- | ---: | ---: | ---: | ---: | ---: |
| Identity | 101.833 | 31.542 | 134.583 | 31.459 | 31.500 |
| Square | 268.833 | 33.667 | 392.332 | 33.041 | 33.459 |
| Gather | 311.874 | 36.916 | 435.458 | 34.958 | 34.750 |

The concrete pipeline entries are deliberately non-inlined for inspectability;
inside them, the visible adapter is forced inline and the opaque adapter is
explicitly non-inlined. All use identical chunk grouping and initialized scratch.
Six visible functions have no indirect calls in optimized IR. The actual
pre-hint reference had outlined buffer-adapter closures with indirect producer
calls. A helper can itself inline while nested closures still prevent fusion.

Two distinct problems were demonstrated:

- Upstream's earlier tree rebuilt endpoints/closures each level. Its rewrite
  removes those orchestration allocations and substantially improves tree time.
  Chunking is also a different grouping/scratch policy, not a bitwise tree fix.
- The local adapter hid producers. Inline hints preserve concrete pipeline
  visibility and remove the remaining large gap. Buffers alone do not solve it;
  zero allocations alone do not establish fusion or throughput parity.

For historical context, before either fix tree combined was about 4.03 ms and
chunks 1.29 ms at this size. Before the latest upstream rewrite, preallocated tree
stages still allocated 73 times and chunks eight; both later record zero in the
stored-producer probe. Do not subtract isolated stage times from full-program
runs or attribute elapsed cost solely to the allocation calls.

Earlier Swift AD controls at N=1,024 measured roughly 8,849 us combined for compiler
loops and 2,260 us for library arrays. They were not rerun after the reduction/
specialization changes; no precise contemporary speedup or universal AD ranking
is claimed.
