#!/usr/bin/env python3
"""Bounded structural capture experiment; not a public API or an AD implementation."""

import argparse
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class View:
    storage: str
    offset: int
    count: int


@dataclass(frozen=True)
class Source:
    kind: str
    count: int
    arg: object
    upstream: object = None

    def reads(self):
        if self.kind == "read":
            return [self.arg]
        return self.upstream.reads() if self.upstream else []


@dataclass(frozen=True)
class Sink:
    kind: str
    view: View
    route: tuple | None = None


class Network:
    def __init__(self):
        self.buffers = {}
        self.versions = {}
        self.writers = {}
        self.readers = {}
        self.drains = []

    def external(self, name, count):
        # Calling this declares a distinct, disjoint external allocation.
        # Aliases MUST be views of the same registered allocation.
        if not name.isidentifier() or name in self.buffers or count < 0:
            raise ValueError("invalid or duplicate storage declaration")
        self.buffers[name] = count
        self.versions[name] = 0
        self.readers[name] = set()
        return self.view(name, 0, count)

    def view(self, name, offset, count):
        if offset < 0 or count < 0 or offset + count > self.buffers[name]:
            raise ValueError("view outside registered allocation")
        return View(name, offset, count)

    @staticmethod
    def overlap(a, b):
        return (a.storage == b.storage
                and max(a.offset, b.offset) < min(a.offset + a.count, b.offset + b.count))

    def drain(self, source, sink):
        reads = source.reads()
        writes = [] if sink.kind == "discard" else [sink.view]
        if sink.route is None:
            expected = sink.view.count
        else:
            expected = len(sink.route)
            if any(i is not None and not 0 <= i < sink.view.count for i in sink.route):
                raise ValueError("scatter route out of bounds")
            # Only accumulation has defined repeated-write semantics in this probe.
            present = [i for i in sink.route if i is not None]
            if sink.kind != "add" and len(set(present)) != len(present):
                raise ValueError("repeated overwrite destinations unsupported")
        if source.count != expected:
            raise ValueError("source/sink shape mismatch")
        if any(self.overlap(r, w) for r in reads for w in writes):
            raise ValueError("overlapping source/destination within a drain unsupported")

        # Resolve lazy reads HERE, rather than when a Source was constructed.
        read_versions = {v.storage: self.versions[v.storage] for v in reads}
        deps = {self.writers[v.storage] for v in reads + writes if v.storage in self.writers}
        for v in writes:
            deps.update(self.readers[v.storage])  # write-after-read: preserve execution order
        previous = {v.storage: self.versions[v.storage] for v in writes}
        number = len(self.drains)
        for v in reads:
            self.readers[v.storage].add(number)
        for v in writes:
            self.versions[v.storage] += 1
            self.writers[v.storage] = number
            self.readers[v.storage].clear()
        self.drains.append((source, sink, read_versions, previous, sorted(deps)))

    def describe(self):
        lines = []
        for i, (source, sink, reads, previous, deps) in enumerate(self.drains):
            inputs = ", ".join(f"{name}@{version}" for name, version in reads.items()) or "generated"
            target = "discard" if sink.kind == "discard" else (
                f"{sink.view.storage}@{previous[sink.view.storage] + 1} "
                f"({sink.kind}, previous={sink.view.storage}@{previous[sink.view.storage]})")
            lines.append(f"d{i}: {inputs} -> {target}; ordered after {deps}")
        return "\n".join(lines)

    def emit(self):
        routes = []

        def region(v):
            return (f"UnsafeMutableBufferPointer(start: {v.storage}Store.buffer.baseAddress"
                    f".map {{ $0.advanced(by: {v.offset}) }}, count: {v.count})")

        def route_literal(route):
            name = f"route{len(routes)}"
            values = ", ".join("nil" if i is None else str(i) for i in route)
            optional = "?" if None in route else ""
            routes.append(f"    let {name}: [Int{optional}] = [{values}]")
            return name

        def expression(s):
            if s.kind == "read":
                return f"Pull(from: UnsafeBufferPointer({region(s.arg)}))"
            if s.kind == "generate":
                return f"Pull(shape: Shape<1>([{s.count}])) {{ i in {s.arg} }}"
            if s.kind == "map":
                return f"({expression(s.upstream)}).map {{ {s.arg} }}"
            if s.kind == "gather":
                route = route_literal(s.arg)
                return (f"gather({expression(s.upstream)}, shape: Shape<1>([{s.count}])) "
                        f"{{ i in Index([{route}[i[0]]]) }}")
            raise ValueError("unknown source")

        statements = []
        for i, (source, sink, _, _, _) in enumerate(self.drains):
            statements.append(f"    // d{i}")
            statements.append(f"    let source{i} = {expression(source)}")
            if sink.kind == "discard":
                target = f"Push<1, Never, Double>(shape: Shape<1>([{source.count}])) {{ _, _ in }}"
            elif sink.kind == "overwrite":
                target = f"Push<1, Never, Double>(into: {region(sink.view)})"
            elif sink.kind == "add":
                v = sink.view
                target = (f"Push<1, Never, Double>(shape: Shape<1>([{v.count}])) "
                          f"{{ i, value in {v.storage}Store.buffer[i[0] + {v.offset}] += value }}")
            else:
                raise ValueError("unknown sink")
            if sink.route is not None:
                route = route_literal(sink.route)
                remap = f"{route}[i[0]].map {{ Index([$0]) }}" if None in sink.route else f"Index([{route}[i[0]]])"
                target = (f"scatter(into: {target}, shape: Shape<1>([{source.count}])) "
                          f"{{ i in {remap} }}")
            statements.append(f"    let sink{i} = {target}")
            statements.append(f"    sink{i}.drain(from: source{i}, using: .sequential())")
        names = list(self.buffers)
        params = ", ".join(f"_ {n}: UnsafeMutableBufferPointer<Double>" for n in names)
        checks = [f"    precondition({n}.count == {size})" for n, size in self.buffers.items()]
        bindings = [f"    let {n}Store = BoundStorage(buffer: {n})" for n in names]
        return (f"func generated({params}) {{\n" + "\n".join(checks + bindings + routes + statements) + "\n}\n")


def read(view):
    return Source("read", view.count, view)


def mapped(source, body):
    # Trusted scalar Swift expression, treated as pure; NOT parsed or differentiated.
    return Source("map", source.count, body, source)


def gathered(source, route):
    if any(not 0 <= i < source.count for i in route):
        raise ValueError("gather route out of bounds")
    return Source("gather", len(route), tuple(route), source)


def fixture():
    g = Network()
    a, b, out = (g.external(name, size) for name, size in [("a", 4), ("b", 4), ("out", 3)])
    early_a = read(a)
    g.drain(Source("generate", 4, "Double(i[0] + 1)"), Sink("overwrite", a))
    g.drain(mapped(early_a, "$0 * 2"), Sink("overwrite", b))
    g.drain(gathered(read(b), [2, 0, 2, 1]), Sink("add", out, (0, 1, 0, None)))
    g.drain(mapped(read(b), "$0 + 1"), Sink("overwrite", a))
    g.drain(Source("generate", 4, "Double(i[0]) * 0"), Sink("overwrite", b))
    g.drain(read(a), Sink("discard", a))
    return g


def checks():
    g = fixture()
    assert g.drains[1][2] == {"a": 1}  # source constructed before d0, read after it
    assert g.drains[3][4] == [0, 1]     # overwriting a must follow its earlier reader
    assert g.drains[4][4] == [1, 2, 3]  # reuse b after both consumers
    assert g.drains[5][2] == {"a": 2}
    assert g.versions == {"a": 2, "b": 2, "out": 1}
    for kind in ("overlap", "shape", "scatter", "gather", "overwrite"):
        h = Network()
        a = h.external("a", 4)
        b = h.external("b", 4)
        try:
            if kind == "overlap":
                h.drain(read(h.view("a", 0, 3)), Sink("overwrite", h.view("a", 1, 3)))
            elif kind == "shape":
                h.drain(read(a), Sink("overwrite", h.view("b", 0, 2)))
            elif kind == "scatter":
                h.drain(read(a), Sink("add", b, (0, 1, 2, 4)))
            elif kind == "gather":
                gathered(read(a), [4])
            else:
                h.drain(read(a), Sink("overwrite", b, (0, 1, 0, 2)))
        except ValueError:
            assert not h.drains and all(v == 0 for v in h.versions.values())
        else:
            raise AssertionError(f"accepted unsupported {kind}")
    # Non-overlapping views of one allocation remain legal (conservatively ordered).
    h = Network()
    h.external("storage", 6)
    h.drain(read(h.view("storage", 0, 3)), Sink("overwrite", h.view("storage", 3, 3)))
    print("capture checks passed: versions, RAW/WAR/WAW order, disjoint views, five rejection cases")


HEADER = '''import Gangline
import GanglineSequential

// Caller owns the buffers. Capturing pointers does not extend their lifetime.
// The generated function is synchronous and all accumulation is sequential.
struct BoundStorage: @unchecked Sendable {
    let buffer: UnsafeMutableBufferPointer<Double>
}

'''

DRIVER = '''
// Independent raw-loop control, not emitted from the structural graph.
func control(_ a: UnsafeMutableBufferPointer<Double>,
             _ b: UnsafeMutableBufferPointer<Double>,
             _ out: UnsafeMutableBufferPointer<Double>) {
    for i in 0..<4 { a[i] = Double(i + 1) }
    for i in 0..<4 { b[i] = a[i] * 2 }
    out[0] += b[2]
    out[1] += b[0]
    out[0] += b[2]
    for i in 0..<4 { a[i] = b[i] + 1 }
    for i in 0..<4 { b[i] = 0 }
}

func invoke(_ body: (UnsafeMutableBufferPointer<Double>,
                     UnsafeMutableBufferPointer<Double>,
                     UnsafeMutableBufferPointer<Double>) -> Void,
            _ a: inout [Double], _ b: inout [Double], _ out: inout [Double]) {
    a.withUnsafeMutableBufferPointer { av in
        b.withUnsafeMutableBufferPointer { bv in
            out.withUnsafeMutableBufferPointer { ov in body(av, bv, ov) }
        }
    }
}

var a = [Double](repeating: -99, count: 4)
var b = [Double](repeating: -99, count: 4)
var out: [Double] = [100, 200, 300]
var expectedA = a, expectedB = b, expectedOut = out
for call in 1...2 {
    invoke(generated, &a, &b, &out)
    invoke(control, &expectedA, &expectedB, &expectedOut)
    precondition(a == expectedA && b == expectedB && out == expectedOut)
    precondition(a == [3, 5, 7, 9] && b == [0, 0, 0, 0])
    precondition(out == [100 + Double(call) * 12, 200 + Double(call) * 2, 300])
}
print("generated Gangline == independent loops; reused caller buffers twice")
print("a=\\(a), b=\\(b), out=\\(out)")
'''

MANIFEST = '''// swift-tools-version: 6.2
import Foundation
import PackageDescription
let ganglineDependency: Package.Dependency = ProcessInfo.processInfo.environment["GANGLINE_PATH"].map {
    .package(name: "swift-gangline", path: $0)
} ?? .package(url: "https://github.com/dataparallel-swift/swift-gangline.git", exact: "0.1.0")
let package = Package(
    name: "NetworkCaptureProbe",
    platforms: [.macOS("26.0")],
    dependencies: [ganglineDependency],
    targets: [.executableTarget(name: "NetworkCaptureGenerated", dependencies: [
        .product(name: "Gangline", package: "swift-gangline"),
        .product(name: "GanglineSequential", package: "swift-gangline")
    ], path: ".", exclude: ["network.txt"])]
)
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    checks()
    g = fixture()
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output / "main.swift").write_text(HEADER + g.emit() + DRIVER)
    (args.output / "Package.swift").write_text(MANIFEST)
    (args.output / "network.txt").write_text(g.describe() + "\n")
    print(g.describe())


if __name__ == "__main__":
    main()
