# PR summary — issue #59: compaction audit and neat-core re-pin

## Summary

Audited prediction, inference and creature loading for whole-creature compaction
and for duplicated structural rewrites. There are none: `neat_ai_predict` loads
a creature, compiles it unchanged through `neat-core` and activates it. Nothing
here moves to the shared Rust compaction API, and under the parent's rule that
"repositories that do not compact must not acquire new runtime compaction", no
compaction call is added. Now that stSoftwareAU/NEAT-AI-core#779 is merged and
released, `neat-core` is re-pinned from `v0.22.16` to the latest release,
`v0.27.0`, and the full gate passes against it. Closes #59.

## Spec

### Intent and Rationale

- Stage 4K of stSoftwareAU/NEAT-AI-core#775 asks each consumer to replace its
  own compaction with the shared core API. When a repository has no compaction,
  the issue says to record the evidence and add no code. That is the case here,
  so the only shipped changes are the dependency pin and package patch bump.

### Essential Design Decisions

- No compaction call is added. Prediction is a read-only path: the creature's
  identity is the SHA-256 of its file bytes (`src/engine.rs` `CreatureFile`),
  and every prediction is pinned to it. Compacting before activation would
  change what is activated without changing that identity.
- `neat-core` moves to `v0.27.0`, the latest release, with
  `cargo update -p neat-core`. Its dependency list is unchanged. The
  `neat_ai_predict` patch version also moves to `0.2.1` so the fleet installer
  rebuilds rather than skipping an existing `0.2.0` installation.
- `parity/parity.ts` keeps `@stsoftware/neat-ai` 7.0.48. It never compacts, so
  the TypeScript adapter (stSoftwareAU/NEAT-AI#4196) is not needed. It is an
  on-demand reference check, not a pin this issue covers.

### Undiscoverable Facts

- stSoftwareAU/NEAT-AI-core#779 closed on 2026-12-01. Its PR (#840, merge commit
  `d1019e5`) is an ancestor of `v0.27.0` (commit `b957a343`), and
  `neat-core/src/lib.rs` there exports `compact_creature` and
  `compact_creature_json`.
- Between `v0.22.16` and `v0.27.0`, `neat-core/src/network.rs` (the activation
  kernel) is byte-identical. `neat-core/src/creature.rs` changes only by an
  added `input_wire_uuid` helper that `compile_creature` now calls. It produces
  the same `input-{i}` key as before. Most of the other changes are in the
  pruning and compaction modules, which this repository does not call.
- The run identity includes `engineVersion` (`src/output.rs`), which `build.rs`
  reads from `Cargo.lock`. Runs made on this head record `0.27.0`, so an output
  directory that holds a `0.22.16` run counts as a different run. The command
  reports it as occupied instead of reusing it.

## Evidence

Backend/CLI repository; there are no UI files in the diff. The diff changes
`Cargo.toml` and `Cargo.lock` (the `neat-core` pin and package patch
version), plus this record.

Audit of every creature-handling path at the head:

| Path                                                  | What it does to the creature                                                                     | Compaction or structural rewrite?            |
| ----------------------------------------------------- | ------------------------------------------------------------------------------------------------ | -------------------------------------------- |
| `src/engine.rs` `load_creature`                       | Reads the bytes, hashes them, calls `neat_core::creature::parse_creature_json`                   | None                                         |
| `src/engine.rs` `Predictor::new`                      | Refuses recurrent or wider-than-archive creatures, calls `neat_core::creature::compile_creature` | None. These are refusals, not rewrites       |
| `src/engine.rs` `Predictor::predict` / `activate_one` | `CompiledNetwork::activate_into` / `activate` per row                                            | None                                         |
| Narrower creature than the archive                    | Feeds the full-width row; only the first `input` values reach input neurons                      | None. The creature is not extended or edited |
| `src/archive.rs`, `src/output.rs`, `src/run.rs`       | Read observations, write predictions and the manifest                                            | Do not touch the creature's structure        |
| `parity/parity.ts` (TypeScript, on demand)            | `Creature.fromJSON` then `creature.activate` from `@stsoftware/neat-ai` 7.0.48                   | None                                         |
| `benches/predict.rs`, `tests/`                        | Build fixture creatures and run them                                                             | None                                         |

How it was checked:

- `grep -rniE 'compact|prune|simplif|tidy|rewrite'` over `src/`, `tests/`,
  `parity/`, `benches/`, `build.rs`, `Cargo.toml` and `README.md` returns no
  hits.
- Read `src/engine.rs` in full. Read `parse_creature_json` and
  `compile_creature` in `neat-core` `v0.22.16`, and diffed `creature.rs`,
  `network.rs` and `squash.rs` between `v0.22.16` and `v0.27.0`.

Serialised creatures and scores are unaffected by the re-pin. The existing tests
listed under Test Plan pass on `v0.27.0`.

## Test Plan

No tests were added or changed. The existing tests cover the behaviour the
re-pin could affect, and all ran on the final head against `neat-core`
`v0.27.0`:

- Parse and refusal: `src/engine.rs` `widthless_creatures_are_refused_on_parse`,
  `a_recurrent_creature_is_refused`, `a_wider_creature_is_refused`.
- Activation semantics: `bulk_is_bit_identical_to_single_record_activation`.
- Engine provenance: `the_engine_version_is_resolved_from_the_lockfile`.
- `./quality.sh < /dev/null`: passed, exit 0, "All quality checks passed." It
  ran every stage: shell syntax, ShellCheck, script tests, spelling, Markdown
  lint, workflow lint, fmt, clippy, compile check, tests, documentation,
  `cargo deny` and `cargo audit`. `cargo-audit` v0.23.0 was installed in the
  container for this run.
- `cargo test -q --locked --workspace --all-features`: 43 passed.

What was not checked: `parity/run.sh` (on demand; it needs a creature file and
network access, and the activation kernel is unchanged between the two pins);
`benches/predict.rs` (no timing comparison was taken, for the same reason).

🤖 Generated with [Claude Code](https://claude.com/claude-code)
