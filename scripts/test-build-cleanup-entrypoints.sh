#!/usr/bin/env bash
# Behavioural parity harness test; no Rust or Deno installation required.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/repo/parity" "$work/repo/scripts" "$work/bin"
cp "$root/parity/run.sh" "$work/repo/parity/run.sh"
cp "$root/scripts/cargo-build-cleanup.sh" "$work/repo/scripts/"
printf '{}' > "$work/creature.json"
cat > "$work/bin/cargo" <<'SH'
#!/usr/bin/env bash
set -eu
if [[ "$1" == metadata ]]; then
  printf '{"target_directory":"%s/target"}\n' "$PWD"
  exit
fi
mkdir -p "${CARGO_TARGET_DIR:-$TEST_REPO/target}/release"
printf '#!/bin/sh\necho prediction-ok\n' > "${CARGO_TARGET_DIR:-$TEST_REPO/target}/release/neat_ai_predict"
chmod +x "${CARGO_TARGET_DIR:-$TEST_REPO/target}/release/neat_ai_predict"
SH
cat > "$work/bin/deno" <<'SH'
#!/usr/bin/env bash
set -eu
[[ "$1" == run ]] || exit 0
while (( $# )); do
  if [[ "$1" == --binary ]]; then "$2"; exit "${TEST_RUN_EXIT:-0}"; fi
  shift
done
exit 1
SH
chmod +x "$work/bin/"*
export PATH="$work/bin:$PATH" TEST_REPO="$work/repo"
unset CARGO_TARGET_DIR CARGO_BUILD_TARGET_DIR NEAT_CARGO_CLEANUP_ROOT || true
for status in 0 7; do
  export TEST_RUN_EXIT="$status"
  actual=0
  bash "$work/repo/parity/run.sh" "$work/creature.json" > "$work/log" 2>&1 || actual=$?
  [[ "$actual" == "$status" ]] || { cat "$work/log"; exit 1; }
  grep -q prediction-ok "$work/log"
  [[ ! -d "$work/repo/target" ]]
  [[ -z "$(find "$work/repo/.rust-build-targets" -type f -name neat_ai_predict -print 2>/dev/null)" ]]
done
export CARGO_TARGET_DIR="$work/shared" TEST_RUN_EXIT=0
mkdir -p "$CARGO_TARGET_DIR"
printf preserved > "$CARGO_TARGET_DIR/sentinel"
bash "$work/repo/parity/run.sh" "$work/creature.json" > "$work/log" 2>&1
[[ -f "$CARGO_TARGET_DIR/sentinel" && -x "$CARGO_TARGET_DIR/release/neat_ai_predict" ]]
printf 'Parity build cleanup: success, failure and caller target passed\n'
