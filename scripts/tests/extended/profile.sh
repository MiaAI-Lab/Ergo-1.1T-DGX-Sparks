#!/usr/bin/env bash
# No Docker daemon, SSH, GPU or local settings required.
set -euo pipefail
cd "$(dirname "$0")/../../.."
root=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/scripts"
cp scripts/{nodes,config,prepare}.sh "$tmp/scripts/"
cp -R patches docker "$tmp/"
cd "$tmp"

profile() {
  env -i PATH="$PATH" HOME="$HOME" "$@" bash -euo pipefail -c '
    source scripts/config.sh
    source scripts/nodes.sh
    printf "%s %s %s %s %s %s\n" "$ZIG_VERSION" "$ERGO_CODEBOOK" "$CONTEXT" "$TF_ERGO_KV5" "${TF_ERGO_PREFILL_W8A8-unset}" "${ERGO_PREFIX-off}"
    compute_patches_hash
  '
}

stock=$(profile)
mcg=$(profile ERGO_MCG=1)
extra=$(profile ERGO_EXTENDED=1)
[[ "$stock" == "0.17.0 mul1 524288 1 unset off"* ]]
[[ "$mcg" == "0.17.0 mcg 262144 0 unset off"* ]]
[[ "$extra" == "0.17.1 mul1 262144 0 0 off"* ]]
[[ "$(profile ERGO_EXTENDED=1 ERGO_PREFIX=single-domain)" == "0.17.1 mul1 262144 0 0 single-domain"* ]]
[[ "$(profile ERGO_EXTENDED=1 CONTEXT=131072)" == "0.17.1 mul1 131072 0 0 off"* ]]
for invalid in ERGO_EXTENDED=2 ERGO_MCG=1 ERGO_PREFIX=unknown ZIG_VERSION=0.17.0; do
  if profile ERGO_EXTENDED=1 "$invalid" > /dev/null 2>&1; then echo "Unexpected success for $invalid" >&2; exit 1; fi
done
if profile ERGO_PREFIX=single-domain > /dev/null 2>&1; then echo "Missing extended build" >&2; exit 1; fi

# An extended-only patch must invalidate exactly one image.
files=(patches/engine-extended/*.patch)
[[ ${#files[@]} == 93 ]]
printf '\n' >> "${files[0]}"
[[ "$(profile)" == "$stock" && "$(profile ERGO_MCG=1)" == "$mcg" ]]
[[ "$(profile ERGO_EXTENDED=1)" != "$extra" ]]
for dir in engine engine-mul1 engine-extended; do
  grep -Fxq "!patches/$dir/**" "$root/.dockerignore"
done
# Load just the environment builder, avoiding any startup side effects.
sed -n '/^common_env() {$/,/^}$/p' "$root/start.sh" > common.sh
for mode in off single-domain; do
  env -i PATH="$PATH" HOME="$HOME" ERGO_EXTENDED=1 ERGO_PREFIX="$mode" bash -euo pipefail -c '
    source scripts/config.sh
    source common.sh
    expected=0
    if [[ "$ERGO_PREFIX" == single-domain ]]; then expected=1; fi
    for rank in 0 1 2 3; do
      common_env "$rank" 3 > launch.args
      for name in REUSE SNAPSHOT HINT; do
        grep -Fxq "TF_ERGO_PREFIX_$name=$expected" launch.args
      done
      for arg in TF_ERGO_PREFIX_SINGLE=0 TF_ERGO_STRUCTURED=1 TF_ERGO_PREFILL_W8A8=0 TF_ERGO_KV5=0; do
        grep -Fxq "$arg" launch.args
      done
    done
  '
done

echo 'Extended profile checks passed.'
