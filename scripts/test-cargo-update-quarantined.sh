#!/usr/bin/env bash
# test-cargo-update-quarantined.sh — hermetic unit tests for the helper
# functions in scripts/cargo-update-quarantined.sh.
#
# No network and no cargo: the crates.io API is replaced by `file://`
# fixtures in a private temporary directory, so the tests are parallel-safe
# and finish in well under a second.
#
# Usage: scripts/test-cargo-update-quarantined.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/cargo-update-quarantined.sh
source "${SCRIPT_DIR}/cargo-update-quarantined.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

failures=0
assert_eq() {
  local description="$1" expected="$2" actual="$3"
  if [[ "$expected" != "$actual" ]]; then
    printf 'FAIL: %s\n  expected: %q\n  actual:   %q\n' "$description" "$expected" "$actual" >&2
    failures=$((failures + 1))
  fi
}

registry='source = "registry+https://github.com/rust-lang/crates.io-index"'
# Fixture `source =` lines go through variables so no line in this script
# starts with `source` unless it is a real source command (Issue #29).
git_source='source = "git+https://example.invalid/gamma?rev=abc#abc"'
cat >"${WORK}/old.lock" <<EOF
version = 4

[[package]]
name = "alpha"
version = "1.0.0"
${registry}
checksum = "00"

[[package]]
name = "beta"
version = "2.0.0"
${registry}
checksum = "00"

[[package]]
name = "my-crate"
version = "0.1.0"
EOF
cat >"${WORK}/new.lock" <<EOF
version = 4

[[package]]
name = "alpha"
version = "1.1.0"
${registry}
checksum = "00"

[[package]]
name = "beta"
version = "2.0.0"
${registry}
checksum = "00"

[[package]]
name = "gamma"
version = "0.3.0"
${git_source}

[[package]]
name = "delta"
version = "0.1.0"
${registry}
checksum = "00"

[[package]]
name = "my-crate"
version = "0.1.0"
EOF

assert_eq "registry_packages lists only crates.io packages, sorted" \
  "$(printf 'alpha 1.0.0\nbeta 2.0.0')" \
  "$(registry_packages "${WORK}/old.lock")"

assert_eq "added_packages reports bumped and newly added registry crates" \
  "$(printf 'alpha 1.1.0\ndelta 0.1.0')" \
  "$(added_packages "${WORK}/old.lock" "${WORK}/new.lock")"

assert_eq "previous_version finds the version a bump replaced" \
  "1.0.0" \
  "$(previous_version "${WORK}/old.lock" "${WORK}/new.lock" alpha)"

assert_eq "previous_version is empty for a newly added crate" \
  "" \
  "$(previous_version "${WORK}/old.lock" "${WORK}/new.lock" delta)"

if is_quarantined 1000 $((1000 + 23 * 3600)) 24; then held=yes; else held=no; fi
assert_eq "is_quarantined holds a version published 23h ago" "yes" "$held"

if is_quarantined 1000 $((1000 + 24 * 3600)) 24; then held=yes; else held=no; fi
assert_eq "is_quarantined releases a version exactly 24h old" "no" "$held"

mkdir -p "${WORK}/api/crates/alpha" "${WORK}/api/crates/beta" "${WORK}/api/crates/delta"
printf '{"version":{"created_at":"2026-06-05T12:33:04.440539Z"}}' >"${WORK}/api/crates/alpha/1.1.0"
printf '{"version":{"created_at":"2024-01-02T03:04:05+00:00"}}' >"${WORK}/api/crates/beta/2.0.0"
printf '{"version":{"created_at":"2024-01-02T03:04:05+00:00"}}' >"${WORK}/api/crates/delta/0.1.0"
CRATES_IO_API="file://${WORK}/api"

assert_eq "published_epoch parses a fractional-second UTC timestamp" \
  "1780662784" \
  "$(published_epoch alpha 1.1.0)"

assert_eq "published_epoch parses an offset timestamp" \
  "1704164645" \
  "$(published_epoch beta 2.0.0)"

if published_epoch missing 9.9.9 >/dev/null 2>&1; then lookup=succeeded; else lookup=failed; fi
assert_eq "published_epoch fails loudly when the crate is not found" "failed" "$lookup"

# Prints the version of crate $2 in lockfile $1, or nothing when absent.
lock_version() {
  awk -v want="$2" '
    /^name = / { pkg = $0; sub(/^name = "/, "", pkg); sub(/"$/, "", pkg) }
    /^version = / && pkg == want {
      ver = $0; sub(/^version = "/, "", ver); sub(/"$/, "", ver)
      print ver
      exit
    }
  ' "$1"
}

# Prints "same" when files $1 and $2 are byte-identical, "different" otherwise.
same_bytes() {
  if cmp -s "$1" "$2"; then echo same; else echo different; fi
}

cat >"${WORK}/Cargo.toml" <<EOF
[package]
name = "my-crate"
version = "0.1.0"
edition = "2024"

[dependencies.beta]
version = "0.1.0"
EOF

assert_eq "package_field reads the [package] name" \
  "my-crate" \
  "$(package_field "${WORK}/Cargo.toml" name)"

assert_eq "package_field reads the [package] version, not a dependency's" \
  "0.1.0" \
  "$(package_field "${WORK}/Cargo.toml" version)"

mkdir -p "${WORK}/bump"
cp "${WORK}/Cargo.toml" "${WORK}/bump/Cargo.toml"
cp "${WORK}/new.lock" "${WORK}/bump/Cargo.lock"

assert_eq "bump_patch_version prints the new patch version" \
  "0.1.1" \
  "$(bump_patch_version "${WORK}/bump/Cargo.toml" "${WORK}/bump/Cargo.lock")"

assert_eq "bump_patch_version rewrites the [package] version" \
  "0.1.1" \
  "$(package_field "${WORK}/bump/Cargo.toml" version)"

assert_eq "bump_patch_version leaves the [dependencies.beta] version alone" \
  'version = "0.1.0"' \
  "$(awk '/^\[dependencies\.beta\]$/ { getline; print; exit }' "${WORK}/bump/Cargo.toml")"

assert_eq "bump_patch_version rewrites the root lock entry" \
  "0.1.1" \
  "$(lock_version "${WORK}/bump/Cargo.lock" my-crate)"

assert_eq "bump_patch_version leaves other crates at the same version string" \
  "$(printf 'alpha 1.1.0\nbeta 2.0.0\ndelta 0.1.0')" \
  "$(registry_packages "${WORK}/bump/Cargo.lock")"

mkdir -p "${WORK}/short"
cat >"${WORK}/short.toml" <<EOF
[package]
name = "my-crate"
version = "0.1"

[dependencies.beta]
version = "0.1.0"
EOF
cp "${WORK}/short.toml" "${WORK}/short/Cargo.toml"
cp "${WORK}/new.lock" "${WORK}/short/Cargo.lock"

if bump_patch_version "${WORK}/short/Cargo.toml" "${WORK}/short/Cargo.lock" >/dev/null 2>&1; then
  refused=no
else
  refused=yes
fi
assert_eq "bump_patch_version refuses a version that is not x.y.z" "yes" "$refused"
assert_eq "a refused bump leaves the manifest unchanged" \
  "same" "$(same_bytes "${WORK}/short/Cargo.toml" "${WORK}/short.toml")"
assert_eq "a refused bump leaves the lockfile unchanged" \
  "same" "$(same_bytes "${WORK}/short/Cargo.lock" "${WORK}/new.lock")"

mkdir -p "${WORK}/noroot"
cat >"${WORK}/no-root.lock" <<EOF
version = 4

[[package]]
name = "alpha"
version = "1.1.0"
${registry}
checksum = "00"
EOF
cp "${WORK}/Cargo.toml" "${WORK}/noroot/Cargo.toml"
cp "${WORK}/no-root.lock" "${WORK}/noroot/Cargo.lock"

if bump_patch_version "${WORK}/noroot/Cargo.toml" "${WORK}/noroot/Cargo.lock" >/dev/null 2>&1; then
  refused=no
else
  refused=yes
fi
assert_eq "bump_patch_version refuses a lockfile without the root package" "yes" "$refused"
assert_eq "a refused bump leaves the manifest unbumped" \
  "same" "$(same_bytes "${WORK}/noroot/Cargo.toml" "${WORK}/Cargo.toml")"
assert_eq "a refused bump leaves the lockfile without the root package unchanged" \
  "same" "$(same_bytes "${WORK}/noroot/Cargo.lock" "${WORK}/no-root.lock")"

# Hermetic cargo stand-in, found first on PATH. Only the call that
# cargo-update-quarantined.sh makes first, `cargo update --quiet` with no
# --package, is supported.
mkdir -p "${WORK}/bin"
cat >"${WORK}/bin/cargo" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == "update --quiet" ]]; then
  cp "$STUB_NEXT_LOCK" ./Cargo.lock
  exit 0
fi
echo "cargo stub: unexpected invocation: $*" >&2
exit 2
EOF
chmod +x "${WORK}/bin/cargo"

proj="${WORK}/proj-changed"
mkdir -p "$proj"
cp "${WORK}/Cargo.toml" "${proj}/Cargo.toml"
cp "${WORK}/old.lock" "${proj}/Cargo.lock"
status=0
(
  cd "$proj" &&
    PATH="${WORK}/bin:${PATH}" CRATES_IO_API="file://${WORK}/api" \
      STUB_NEXT_LOCK="${WORK}/new.lock" "${SCRIPT_DIR}/cargo-update-quarantined.sh"
) >/dev/null || status=$?
assert_eq "main exits 0 when the lockfile changes" "0" "$status"
assert_eq "main bumps the manifest version when the lockfile changes" \
  "0.1.1" "$(package_field "${proj}/Cargo.toml" version)"
assert_eq "main bumps the root lock entry when the lockfile changes" \
  "0.1.1" "$(lock_version "${proj}/Cargo.lock" my-crate)"
assert_eq "main keeps the updated dependency version in the lockfile" \
  "1.1.0" "$(lock_version "${proj}/Cargo.lock" alpha)"

proj="${WORK}/proj-unchanged"
mkdir -p "$proj"
cp "${WORK}/Cargo.toml" "${proj}/Cargo.toml"
cp "${WORK}/old.lock" "${proj}/Cargo.lock"
status=0
(
  cd "$proj" &&
    PATH="${WORK}/bin:${PATH}" CRATES_IO_API="file://${WORK}/api" \
      STUB_NEXT_LOCK="${WORK}/old.lock" "${SCRIPT_DIR}/cargo-update-quarantined.sh"
) >/dev/null || status=$?
assert_eq "main exits 0 when the lockfile is unchanged" "0" "$status"
assert_eq "main leaves the manifest byte-identical when the lockfile is unchanged" \
  "same" "$(same_bytes "${proj}/Cargo.toml" "${WORK}/Cargo.toml")"
assert_eq "main leaves the lockfile byte-identical when unchanged" \
  "same" "$(same_bytes "${proj}/Cargo.lock" "${WORK}/old.lock")"

if [[ "$failures" -ne 0 ]]; then
  echo "test-cargo-update-quarantined: ${failures} assertion(s) failed" >&2
  exit 1
fi
echo "test-cargo-update-quarantined: all assertions passed"
