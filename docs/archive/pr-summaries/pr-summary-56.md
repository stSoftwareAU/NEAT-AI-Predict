# PR summary — Issue #56: the weekly cargo-upgrade PR never bumps the crate version

## Summary

`scripts/cargo-update-quarantined.sh` now bumps the root package's patch
version, in `Cargo.toml` and in its matching `Cargo.lock` entry, whenever the
quarantined `cargo update` changed `Cargo.lock`. The weekly `cargo-upgrade.yml`
pull request therefore carries the bump itself, so `scripts/runlib.sh` rebuilds
the binary on fleet hosts. The branch is regenerated from `Develop` on every
run, so the bump is idempotent and the force-push can no longer wipe it. Closes
#56.

## Spec

### Intent and Rationale

- The bump lives in the script, not in a hand-added commit.
  `peter-evans/create-pull-request` rebuilds `chore/cargo-upgrade` from
  `Develop` and force-pushes it on each run, so the generator is the only place
  a bump survives.
- The decision is `cmp -s` of the lockfile before and after the update. An
  abandoned update (lock restored) or a no-op update leaves both files
  byte-identical, and the existing `exit 1` paths stop before the bump.

### Essential Design Decisions

- The old `main` is renamed `update_lockfile` with an unchanged body. The new
  `main` runs it, then
  `bump_if_lock_changed "$ORIGINAL_LOCK" Cargo.toml Cargo.lock`.
- `bump_patch_version` rewrites only the `version` line inside `[package]`, and
  only the `[[package]]` lock entry whose name matches and which has no
  `source =` line. Each rewrite must hit exactly one line; both are checked
  before either file is replaced, and each `mv` is checked, so a failure leaves
  both files untouched and exits non-zero.
- A version that is not `x.y.z` is refused, not guessed at.
- The workflow's `commit-message`, `title`, pins and keys are unchanged. Only
  its header comment and PR `body:` text now say that the bump happens and that
  hand-pushed commits are replaced.

### Undiscoverable Facts

- Intent revalidation: review — reviewed Develop@cb52512c5725 — since
  2026-11-23T06:20:56Z (issue opened) — 10 overlapping, 0 cited by an owner, 0
  delivered by this issue. Classification: **actionable**. No listed commit
  touches the script or its test. #57 only bumps the create-pull-request pin.
  #51 (`5f88eb02397e`) merged lockfile-only, which confirms the defect, and the
  later version bumps (#59, #67, #70) were made by hand.
- `./quality.sh` cannot run in this container: it stops at
  `quality.sh: 'cargo-audit' is required`. Every non-Rust step was run by hand
  instead (see Test Plan).

## Evidence

This is a CLI/CI script change with no UI. Its behaviour is covered by the
hermetic script tests below.

```mermaid
flowchart LR
    A[cargo update + quarantine hold-back] --> B{Cargo.lock changed?}
    B -- no --> C[versions stay put]
    B -- yes --> D[bump patch in Cargo.toml + root Cargo.lock entry]
    D --> E[create-pull-request regenerates chore/cargo-upgrade from Develop]
    C --> E
```

On a temporary copy of this repository's real `Cargo.toml` and `Cargo.lock`,
`bump_patch_version` printed `0.2.4`. `diff` showed that only `Cargo.toml:3` and
`Cargo.lock:234` changed (`0.2.3` → `0.2.4`).

## Test Plan

- `scripts/test-cargo-update-quarantined.sh` keeps every existing assertion and
  adds these cases:
  - `package_field` reads the `[package]` name and version, not the
    `[dependencies.beta]` version.
  - `bump_patch_version` happy path: prints `0.1.1` and rewrites the manifest
    and root lock entry. The `[dependencies.beta]` `0.1.0` line and the
    `delta 0.1.0` registry crate stay put; they share the old version string, so
    they discriminate.
  - Refusals: a manifest version `0.1` (not x.y.z), and a lock with no root
    entry. Each exits non-zero and leaves both files byte-identical.
  - End to end, the real script is run as its own process in a temporary
    project, with a `cargo` stub first on `PATH` and a `file://` crates.io
    fixture:
    - When the lockfile changes, it exits 0, both versions move to `0.1.1`, and
      `alpha` is updated.
    - When the lockfile is unchanged, it exits 0 and `Cargo.toml` and
      `Cargo.lock` are byte-identical.
  - The stub supports only the one call the no-hold-back path makes
    (`cargo update --quiet`, which rewrites `./Cargo.lock` and exits 0). Any
    other invocation exits 2.
- Red/green: with `scripts/cargo-update-quarantined.sh` restored to `HEAD~1`
  (base), the test failed with 7 assertions. Those included "main bumps the root
  lock entry when the lockfile changes", which expected `0.1.1` and got `0.1.0`.
  With the fix, it prints
  `test-cargo-update-quarantined: all assertions passed`.
- Not covered by a test: the `mv`-failure branches in `bump_patch_version`. They
  cannot be forced portably in the hermetic test.
- The non-Rust steps of `./quality.sh` were run by hand on the final head, and
  all passed: `bash -n` on every script, `shellcheck -x --severity=style`,
  `scripts/test-build-cleanup-entrypoints.sh`,
  `scripts/test-cargo-update-quarantined.sh`, `scripts/test-script-refs.sh`,
  `scripts/test-ci-script-tests.sh`, `scripts/test-runlib.sh`,
  `scripts/spell-check.sh`, `markdownlint-cli2` and `actionlint`.
- The Rust steps (fmt, Clippy, check, tests, docs, `cargo deny`, `cargo audit`)
  were not run. This diff changes no Rust or Cargo file.

<!-- vibe-quality-gate-skipped reason="./quality.sh exits at its tool check because cargo-audit is not installed in this container; every non-Rust step was run by hand and passed, and the diff touches no Rust or Cargo file" -->

**Docs sweep**: grepped `cargo-update-quarantined`, `cargo-upgrade`,
`chore/cargo` and `patch version`. Updated the `cargo-upgrade.yml` row in
`README.md`, `CONTRIBUTING.md` (version-bump bullet), the workflow header and
`body:` text, and the script header and exit codes.

**Not done / remaining risk**: the workflow itself has not been run on GitHub;
its next scheduled run is the first real exercise. The full `./quality.sh` did
not run here (see above).
