#!/usr/bin/env bash
# cargo-update-quarantined.sh — `cargo update` that honours the fleet's
# external-dependency quarantine.
#
# Runs `cargo update`, then looks up the crates.io publish time of every
# registry crate version the update introduced. A version published less than
# VIBE_BUMP_QUARANTINE_HOURS (default 24) ago is held back with
# `cargo update --precise <previous version>`. When a young version has no
# single previous version to return to (a newly added transitive crate), the
# whole update is abandoned and Cargo.lock is restored, so nothing younger
# than the quarantine ever reaches a pull request.
#
# When Cargo.lock changes, the root package's patch version is bumped in
# Cargo.toml and in its Cargo.lock entry. CONTRIBUTING requires a bump for
# shipped changes, and scripts/runlib.sh skips the fleet rebuild while the
# installed version stamp matches the crate version. The cargo-upgrade branch
# is rebuilt from Develop on every run, so a bump pushed by hand would be lost.
#
# Usage: scripts/cargo-update-quarantined.sh
#
# Environment:
#   VIBE_BUMP_QUARANTINE_HOURS  quarantine window in hours (default 24)
#   CRATES_IO_API               API base URL (default https://crates.io/api/v1)
#
# Exit codes:
#   0 — Cargo.lock updated (or deliberately left unchanged, as reported)
#   1 — a lookup or cargo command failed, the hold-back did not converge, or
#       the version bump failed
set -euo pipefail

CRATES_IO_API="${CRATES_IO_API:-https://crates.io/api/v1}"
REGISTRY_SOURCE='registry+https://github.com/rust-lang/crates.io-index'
MAX_ROUNDS=5

# Prints "name version" for every crates.io package in a Cargo.lock, sorted.
registry_packages() {
  awk -v source="\"${REGISTRY_SOURCE}\"" '
    /^\[\[package\]\]/ { name = ""; version = ""; next }
    /^name = /         { name = $3; gsub(/"/, "", name); next }
    /^version = /      { version = $3; gsub(/"/, "", version); next }
    /^source = /       { if ($3 == source) print name " " version }
  ' "$1" | LC_ALL=C sort -u
}

# Prints "name version" pairs present in the NEW lockfile but not the OLD one.
added_packages() {
  LC_ALL=C comm -13 <(registry_packages "$1") <(registry_packages "$2")
}

# Prints the publish time of crate $1 version $2 as seconds since the epoch.
published_epoch() {
  curl -sSf --max-time 30 --retry 3 \
    -A "cargo-update-quarantined (https://github.com/stSoftwareAU)" \
    "${CRATES_IO_API}/crates/$1/$2" |
    jq -er '.version.created_at
      | sub("\\.[0-9]+"; "")
      | sub("\\+00:00$"; "Z")
      | fromdateiso8601'
}

# Succeeds when a version published at epoch $1 is still inside the
# quarantine of $3 hours at time $2.
is_quarantined() {
  (($2 - $1 < $3 * 3600))
}

# Prints the single version of crate $3 in OLD lockfile $1 that is absent
# from NEW lockfile $2; prints nothing when there is none or more than one.
previous_version() {
  local candidates
  candidates="$(LC_ALL=C comm -23 <(registry_packages "$1") <(registry_packages "$2") |
    awk -v name="$3" '$1 == name { print $2 }')"
  if [[ -n "$candidates" && "$(printf '%s\n' "$candidates" | wc -l)" -eq 1 ]]; then
    printf '%s\n' "$candidates"
  fi
}

# Prints field $2 (e.g. name, version) of the [package] table in manifest $1,
# quotes stripped; prints nothing when the field is absent.
package_field() {
  awk -v field="$2" '
    /^\[/ { in_package = ($0 == "[package]"); next }
    in_package && $0 ~ ("^" field "[ \t]*=") {
      value = $0
      sub(/^[^=]*=[ \t]*/, "", value)
      gsub(/"/, "", value)
      print value
      exit
    }
  ' "$1"
}

# Bumps the patch version of the root package in manifest $1 and in its
# Cargo.lock entry $2, then prints the new version. Both rewrites are checked
# before either file is replaced, so a failure leaves both untouched.
bump_patch_version() {
  local manifest="$1" lock="$2" name version new_version
  local manifest_tmp lock_tmp manifest_hits lock_hits
  name="$(package_field "$manifest" name)"
  version="$(package_field "$manifest" version)"
  if [[ -z "$name" ]]; then
    echo "bump_patch_version: no [package] name in ${manifest}" >&2
    return 1
  fi
  if ! [[ "$version" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    echo "bump_patch_version: version '${version}' in ${manifest} is not x.y.z" >&2
    return 1
  fi
  new_version="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$((10#${BASH_REMATCH[3]} + 1))"

  # cp -p keeps the original file mode on the temporary copies.
  manifest_tmp="$(mktemp)"
  lock_tmp="$(mktemp)"
  if ! cp -p "$manifest" "$manifest_tmp" || ! cp -p "$lock" "$lock_tmp"; then
    rm -f "$manifest_tmp" "$lock_tmp"
    echo "bump_patch_version: cannot copy ${manifest} or ${lock}; neither file changed" >&2
    return 1
  fi

  manifest_hits="$(awk -v old="$version" -v new="$new_version" -v out="$manifest_tmp" '
    BEGIN { hits = 0 }
    /^\[/ { in_package = ($0 == "[package]") }
    in_package && $0 == ("version = \"" old "\"") {
      print ("version = \"" new "\"") > out
      hits++
      next
    }
    { print > out }
    END { print hits }
  ' "$manifest")" || manifest_hits=0

  # Buffers each [[package]] block so the version line can be chosen by the
  # block's name and by the absence of a source line.
  lock_hits="$(awk -v want="$name" -v old="$version" -v new="$new_version" -v out="$lock_tmp" '
    function finish(   i) {
      if (pkg == want && !has_source && ver_idx > 0 && buf[ver_idx] == ("version = \"" old "\"")) {
        buf[ver_idx] = ("version = \"" new "\"")
        hits++
      }
      for (i = 1; i <= nbuf; i++) print buf[i] > out
      nbuf = 0; pkg = ""; has_source = 0; ver_idx = 0
    }
    BEGIN { hits = 0; nbuf = 0 }
    /^\[\[package\]\]$/ { finish() }
    {
      buf[++nbuf] = $0
      if ($0 ~ /^name = /) { pkg = $0; sub(/^name = "/, "", pkg); sub(/"$/, "", pkg) }
      if ($0 ~ /^source = /) has_source = 1
      if ($0 ~ /^version = / && ver_idx == 0) ver_idx = nbuf
    }
    END { finish(); print hits }
  ' "$lock")" || lock_hits=0

  if [[ "$manifest_hits" -ne 1 ]]; then
    rm -f "$manifest_tmp" "$lock_tmp"
    echo "bump_patch_version: expected one [package] version = \"${version}\" in ${manifest}, found ${manifest_hits}; neither file changed" >&2
    return 1
  fi
  if [[ "$lock_hits" -ne 1 ]]; then
    rm -f "$manifest_tmp" "$lock_tmp"
    echo "bump_patch_version: expected one root entry ${name} ${version} in ${lock}, found ${lock_hits}; neither file changed" >&2
    return 1
  fi
  # Called as `x="$(bump_patch_version ...)" || ...`, so errexit is off here:
  # each move is checked explicitly.
  if ! mv "$manifest_tmp" "$manifest"; then
    rm -f "$manifest_tmp" "$lock_tmp"
    echo "bump_patch_version: cannot replace ${manifest}; neither file changed" >&2
    return 1
  fi
  if ! mv "$lock_tmp" "$lock"; then
    rm -f "$lock_tmp"
    echo "bump_patch_version: bumped ${manifest} but could not update ${lock}; the two files are now out of step" >&2
    return 1
  fi
  echo "$new_version"
}

# Bumps the crate version when the update changed the lockfile. Arguments:
# original lockfile, manifest, lockfile.
bump_if_lock_changed() {
  local original="$1" manifest="$2" lock="$3" version new_version
  version="$(package_field "$manifest" version)"
  if cmp -s "$original" "$lock"; then
    echo "Cargo.lock is unchanged; the crate version stays at ${version}."
    return 0
  fi
  new_version="$(bump_patch_version "$manifest" "$lock")" || return 1
  echo "Cargo.lock changed; bumped the crate version from ${version} to ${new_version} in ${manifest} and ${lock}."
}

# Runs the quarantined cargo update and leaves Cargo.lock updated, or restored.
update_lockfile() {
  local hours="${VIBE_BUMP_QUARANTINE_HOURS:-24}"
  if ! [[ "$hours" =~ ^[0-9]+$ ]]; then
    echo "VIBE_BUMP_QUARANTINE_HOURS must be a whole number of hours, got '$hours'" >&2
    exit 1
  fi

  # Global, not local: the EXIT trap runs after main has returned.
  ORIGINAL_LOCK="$(mktemp)"
  trap 'rm -f "$ORIGINAL_LOCK"' EXIT
  cp Cargo.lock "$ORIGINAL_LOCK"
  local original="$ORIGINAL_LOCK"

  cargo update --quiet

  local round now name version published previous held held_any=0
  for ((round = 1; round <= MAX_ROUNDS; round++)); do
    now="$(date +%s)"
    held=0
    while read -r name version; do
      [[ -z "$name" ]] && continue
      published="$(published_epoch "$name" "$version")"
      if ! is_quarantined "$published" "$now" "$hours"; then
        continue
      fi
      held=1
      held_any=1
      previous="$(previous_version "$original" Cargo.lock "$name")"
      if [[ -z "$previous" ]]; then
        echo "${name} ${version} is inside the ${hours}h quarantine and has no single previous version to hold back to."
        echo "Restoring Cargo.lock: no update is proposed this run."
        cp "$original" Cargo.lock
        return 0
      fi
      echo "Holding back ${name} ${version} (inside the ${hours}h quarantine) at ${previous}."
      cargo update --quiet --package "${name}@${version}" --precise "$previous"
    done < <(added_packages "$original" Cargo.lock)

    if [[ "$held" -eq 0 ]]; then
      if [[ "$held_any" -eq 1 ]]; then
        echo "Cargo.lock updated; versions inside the ${hours}h quarantine were held back."
      else
        echo "Cargo.lock updated; every new version is older than ${hours}h."
      fi
      return 0
    fi
  done

  echo "Holding back quarantined versions did not converge after ${MAX_ROUNDS} rounds." >&2
  cp "$original" Cargo.lock
  exit 1
}

main() {
  update_lockfile "$@"
  bump_if_lock_changed "$ORIGINAL_LOCK" Cargo.toml Cargo.lock
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
