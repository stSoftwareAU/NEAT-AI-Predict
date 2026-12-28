# Compaction family release synchronisation

This update continues [issue #59](https://github.com/stSoftwareAU/NEAT-AI-Predict/issues/59)
and the [family acceptance gate](https://github.com/stSoftwareAU/NEAT-AI-core/issues/780).
The earlier [audit](archive/pr-summaries/pr-summary-59.md) is retained as a
historical record of the proposed `v0.27.0` update in PR #63. Its statements
about the latest release and byte-identical activation apply to that earlier
comparison, not to this update.

## Published dependency

Predict now pins core `v0.30.2`, commit
`ca0a73d326567799f5bf024bb17f68c9d7339ce4`, with the compatible `0.30` version
constraint required by the dependency policy. The lockfile is resolved from
that published tag. No sibling checkout or unmerged revision is used.
The Predict package patch version becomes `0.2.2`, so the normal fleet
installer rebuilds an older installation rather than retaining its old core.

Predict has no family pin-mover script. The pin and compatible version
constraint were updated together, then `cargo update -p neat-core` refreshed
the lockfile without changing other dependencies.

## Behaviour and rollback

The existing read-only prediction path still loads and hashes the creature,
compiles it through core, and activates rows. No compaction, graph rewrite or
fallback is introduced. Run provenance records the actual resolved engine
version and source, so outputs from the previous engine are not silently
reused as current results.

The core release includes the shared overflow-safe `ISRU` and `BENT_IDENTITY`
implementations from core #836. Consequently this record does not claim every
extreme input is bit-identical to core `v0.27.0`. The normal public compiler
still performs duplicate validation; its new edge-removal shortcut is private
to core and is not used by Predict.

If this update needs rollback, revert its dependency and package-version
changes through the normal release process. Preserve the engine identity in
existing output manifests; never relabel an old run as a different engine.
At the time of this dependency update, the on-demand TypeScript parity
harness was a separate reference check, awaiting the TypeScript cutover.
Current reference checks use stored TypeScript answers under `tests/fixtures/`.

## Verification

On 5 December 2026, `./quality.sh` passed with the published core pin and the
repository's Rust `1.99.0` toolchain. All required stages ran: shell syntax,
ShellCheck, script contracts, codespell, Markdown and workflow lint, formatting,
strict clippy, compile checks, all 43 Rust tests, documentation, cargo-deny and
cargo-audit. No test or gate was weakened or skipped. The existing tests cover
parse refusals, bulk versus single-record activation, archive/output contracts
and engine provenance.

The on-demand TypeScript parity harness and throughput benchmark were not run
for this dependency update. This record establishes the full local gate and
published dependency compatibility, not final family acceptance or a new
prediction performance claim.
