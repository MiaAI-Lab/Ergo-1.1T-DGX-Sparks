#!/usr/bin/env bash
# Recipe self-checks: bash syntax, config defaults, patch numbering, template presence.
set -euo pipefail
REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)

for s in "$REPO_ROOT/patches/series.sh" "$REPO_ROOT"/scripts/tests/extended/*.sh "$REPO_ROOT/start.sh" "$REPO_ROOT/start-switchless.sh" "$REPO_ROOT/stop.sh" "$REPO_ROOT"/scripts/*.sh; do
  bash -n "$s"
done

# memavail.sh reads Linux procfs. The other checks also run on macOS.
if [[ $(uname -s) == Linux ]]; then
  "$REPO_ROOT/scripts/memavail.sh" >/dev/null
fi

# Verify patches are monotonically numbered and non-empty in each directory
check_patch_dir() {
  local dir="$1"
  shopt -s nullglob
  local ps=("$dir"/*.patch)
  test "${#ps[@]}" -gt 0 || { echo "No patches found in $dir" >&2; exit 1; }
  local prev=""
  for p in "${ps[@]}"; do
    local base="${p##*/}"
    local num="${base%%-*}"
    [[ "$num" =~ ^[0-9]{4}$ ]] || { echo "Bad patch prefix: $base" >&2; exit 1; }
    [[ -z "$prev" || "$num" > "$prev" ]] || { echo "Out-of-order patch: $base after $prev" >&2; exit 1; }
    prev="$num"
  done
  echo "${#ps[@]}"
}

n_base=$(check_patch_dir "$REPO_ROOT/patches/engine")
n_mul1=$(check_patch_dir "$REPO_ROOT/patches/engine-mul1")

n_extended=$(check_patch_dir "$REPO_ROOT/patches/engine-extended")
bash "$REPO_ROOT/scripts/tests/extended/profile.sh"
test -s "$REPO_ROOT/templates/ergo.jinja"
echo "All Ergo TP4 recipe checks passed (${n_base} base engine patches + ${n_mul1} mul1 patches + ${n_extended} optional patches)."
