# Gangline + Differentiation

Generate forward- and/or reverse-mode derivatives of Gangline programs.

## Scope

Explore forward- and reverse-mode differentiation of Gangline programs.

## Research and development

Run the standalone [reconstruction probe](scripts/ad-reconstruction-probe.swift)
with `scripts/run-linux.sh swift scripts/ad-reconstruction-probe.swift`, or
`swift scripts/ad-reconstruction-probe.swift` on macOS. It checks small concrete
array and scalar tape mechanisms, not the historical benchmark claims.

Check portable Markdown links and diagrams with
`python3 scripts/check-research-docs.py`. This checks local targets, including
heading anchors, and rejects links to excluded evidence or outside the repository.

## Development tooling

The package is a manifest-only scaffold with no buildable library or test targets
yet. Build/test entry points are provided for implementation work; the standalone
research probe and documentation/preflight checks can run now.

Preflight requires the SwiftFormat and SwiftLint versions pinned in
`.swiftformat-version` and `.swiftlint-version`, plus Bash, Git and ripgrep.
The Linux runner uses native Swift on Linux or Podman with Swift 6.3.3 Noble
on macOS.

`Package.swift` resolves local Gangline and Multiarray dependencies through
`GANGLINE_PATH` and `MULTIARRAY_PATH`, with sibling-path defaults. Package builds
need those checkouts visible in the execution environment. The macOS container
runner currently mounts only this repository, so its default mount does not
provide the sibling dependencies. The standalone probe does not require them.
