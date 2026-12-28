## Summary

Replaced the on-demand Deno parity harness with a public-library Cargo test
against stored TypeScript predictions. The reference creature and rows are
made up, so a public checkout can run the test without private data or Deno.
Closes #89.

## Spec

### Intent and Rationale

- Preserve the TypeScript comparison after retiring the TypeScript package,
  using its recorded answers rather than computing expectations with Rust.
- Ordinary Cargo tests already run in `cargo-quality.yml`; no new CI job is
  needed.

### Essential Design Decisions

- `tests/fixtures/` records the creature, eight f32 input rows, sixteen outputs,
  package version and exact one-off generation source with file digests.
- The test calls the public `run` API using `tests/common/` archive fixtures
  and compares written predictions. The comparison owner is the test-local
  `compare_outputs`, shared with its boundary tests: absolute difference at
  most 0.00001, equal output counts and finite values on both sides.
- Removed the retired harness's exclusive cleanup test and both invocations.
  Existing runlib build-cleanup protection remains. Extended the existing CI
  script-test validator with positive and negative retirement cases.
- Production prediction behaviour is unchanged; the reference test pins
  behaviour already present on the base branch. No regression red run is
  claimed for this test-only enhancement.

### Undiscoverable Facts

- Intent revalidation: unverified — reviewed Develop@64616df8ef03 — since
  2026-12-27T02:35:02Z (issue opened) — NOT verified: `cargo-quality.yml` is
  named without a directory and is not a file at the root of Develop, so it
  was not checked. Classification: **actionable**. A fresh GitHub commits API
  query for all Develop commits since that timestamp returned an empty list;
  this covers the named files including `.github/workflows/cargo-quality.yml`.
  There is no current `INTENT.md` in this checkout.
- Deno 2.9.9 on aarch64 Linux successfully generated the stored outputs through
  JSR `@stsoftware/neat-ai` 7.0.48 `Creature.activate`; generation reported that
  package version. Rust did not generate the expected predictions.
- The first gate attempt stopped at missing `cargo-audit`. Installing CI's
  pinned 0.22.2 and adding its install directory to the command's PATH allowed
  the complete gate to pass.
- Independent reviewer agents were not dispatched: this executor assignment
  explicitly says “Do not delegate”. The assessments below are local checks,
  not independent reviewer verdicts.

## Evidence

Backend test and CLI library coverage; no visual surface changed.
#89: Replace the Deno parity check with the Rust library.

```mermaid
flowchart LR
    TS[TypeScript 7.0.48 generation] --> F[Stored fixture answers]
    I[Made-up creature and f32 rows] --> TS
    I --> R[Public Rust run API]
    R --> P[Written predictions]
    F --> C[Finite values, counts and tolerance check]
    P --> C
    C --> CI[Ordinary Cargo tests]
```

## Acceptance Criteria

Self-assessment; no independent-review provenance is claimed.

- **met** — The test runs in CI without Deno and refuses a change larger than
  the tolerance. — evidence: `tests/run.rs::predictions_match_stored_typescript_answers`,
  `tests/run.rs::parity_comparison_accepts_the_boundary_and_rejects_larger_differences`
  and the existing Cargo test job in `.github/workflows/cargo-quality.yml`.
- **met** — The stored creature and rows come from a public repository or are
  made up. — evidence: `tests/fixtures/typescript-creature.json`,
  `tests/fixtures/typescript-answers.json` and generation provenance in
  `tests/fixtures/README.md`.

## Standards Review

Local review only; independent sub-agent review was prohibited by the executor
assignment. Checked fixture provenance, finite-value refusal, tolerance edges,
output counts, existing assertion preservation, documentation references and
scope. No new production API or dependency was introduced. The staged hidden
paths were `.github/workflows/shellcheck.yml` and the already re-allowed
`.oss-scanner/threat_model.md`.

## Test Plan

- [x] Generate TypeScript references with the formerly pinned package.
- [x] Add public-library comparison and boundary checks.
- [x] Remove `parity/`, its exclusive test and both gate invocations.
- [x] Update current docs, retaining historical archive records.
- [x] Run targeted checks and the full local gate.

Results on implementation commit `da81398`:

- `cargo test --locked --test run`: passed, nine tests. The stored-reference
  test checks predictions through archive loading, activation and output
  writing. `parity_comparison_accepts_the_boundary_and_rejects_larger_differences`
  accepts zero, half-tolerance and exact-tolerance differences in both
  directions, and rejects differences just above the tolerance.
- `tests/run.rs::parity_comparison_rejects_non_finite_values_and_wrong_counts`
  covers NaN and both infinities in actual and expected values, missing and
  extra outputs, with finite equal values as an allowed control. Existing
  test assertions in `tests/run.rs` were retained.
- `cargo clippy --locked --test run -- -D warnings`: passed.
- `scripts/test-ci-script-tests.sh`: passed, including removal of only the CI
  invocation (uncovered local test) and removal of both invocations (remaining
  local test still covered). Existing matcher semantics were reused.
- `scripts/test-script-refs.sh`, `scripts/test-runlib.sh`, targeted ShellCheck,
  actionlint and Markdown lint: passed. The 26 runlib assertions retain
  successful and failed-build cleanup, preservation of operator targets and
  preservation of the previous installation on failure.
- Deleted `scripts/test-build-cleanup-entrypoints.sh` exclusively exercised
  `parity/run.sh`; “Delete `parity/`” retires that functionality. Its success,
  failure and shared-target assertions no longer have that caller to protect.
- `./quality.sh < /dev/null`: passed after installing the missing audit tool.
  Shell syntax, ShellCheck, script tests, spelling, Markdown/workflow lint,
  formatting, Clippy, compile checks, Cargo tests, docs, cargo-deny and
  cargo-audit all completed successfully.
- Documentation sweep covered README, CONTRIBUTING, engine comments, scanner
  brief and the compaction release record. Historical archive summaries and
  the dated verification statement remain historical. No twinned tolerance
  implementation remains from the retired harness.

## Merge verification

GitHub CI and routine independent review remain pending. No push or PR creation
was assigned to this executor pass.

Not checked: independent reviewer agents (delegation prohibited), GitHub CI and
production creatures. Remaining limitation: the stored reference covers one
small forward-only creature, not the full TypeScript activation catalogue.
