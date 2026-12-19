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
    test "$TP" = 4
    test "$PARALLEL" = 4
    test "$KV" = fp8
    test "$PREFILL_SHARE" = 0.68
    test "$DSPARK_DIR" = "$HOME/models/hf/Ergo-dspark"
    test "$DSPARK_HF_REPO" = Amazon-FMR/Ergo-dspark
    if [[ "$ERGO_CODEBOOK" == mcg ]]; then
      test "$ERGO_MCG" = 1
      test "$MODEL_DIR" = "$HOME/models/hf/Ergo-1.1T-EXL3-2.5bpw"
    else
      test "$ERGO_MCG" = 0
      test "$MODEL_DIR" = "$HOME/models/hf/Ergo-1.1T-EXL3-2.5bpw-mul1"
    fi
    printf "%s %s %s %s %s %s\n" "$ZIG_VERSION" "$ERGO_CODEBOOK" "$CONTEXT" "$TF_ERGO_KV5" "${TF_ERGO_PREFILL_W8A8-unset}" "${ERGO_PREFIX-off}"
    compute_patches_hash
  '
}

stock=$(profile)
mcg=$(profile ERGO_MCG=1)
extra=$(profile ERGO_EXTENDED=1)
test "${stock##*$'\n'}" != "${mcg##*$'\n'}"
test "${stock##*$'\n'}" != "${extra##*$'\n'}"
[[ "$stock" == "0.17.0 mul1 524288 1 unset off"* ]] || exit 1
[[ "$mcg" == "0.17.0 mcg 262144 0 unset off"* ]] || exit 1
[[ "$extra" == "0.17.1 mul1 262144 0 0 off"* ]] || exit 1
[[ "$(profile ERGO_EXTENDED=1 ERGO_PREFIX=single-domain)" == "0.17.1 mul1 262144 0 0 single-domain"* ]] || exit 1
[[ "$(profile ERGO_EXTENDED=1 CONTEXT=131072)" == "0.17.1 mul1 131072 0 0 off"* ]] || exit 1
for invalid in ERGO_EXTENDED=2 ERGO_MCG=1 ERGO_PREFIX=unknown ZIG_VERSION=0.17.0; do
  if profile ERGO_EXTENDED=1 "$invalid" > /dev/null 2>&1; then echo "Unexpected success for $invalid" >&2; exit 1; fi
done
if profile ERGO_PREFIX=single-domain > /dev/null 2>&1; then echo "Missing extended build" >&2; exit 1; fi

# The image label must survive a fresh checkout at a different path.
mkdir other
cp -R docker scripts patches other/
[[ "$(cd other && profile ERGO_EXTENDED=1)" == "$extra" ]] || exit 1

if (cd other && mv patches/engine-extended/9096-*.patch last.patch && profile ERGO_EXTENDED=1 >/dev/null 2>&1); then
  echo 'Accepted an incomplete extended patch set' >&2
  exit 1
fi
for invalid in CONTEXT=8192 TF_ERGO_DSPARK_FP8_KV=1 TF_ERGO_DSPARK_S8_KV=0 TF_ERGO_DSPARK_TAP_SHIFT=1 TF_ERGO_DSPARK_CAUSAL=0 TF_ERGO_DSPARK_WINDOW=32768; do
  if profile ERGO_EXTENDED=1 ERGO_PREFIX=single-domain "$invalid" >/dev/null 2>&1; then exit 1; fi
done

# Check both directions when a user supplies an existing image.
check_image() {
  env -i PATH="$PATH" HOME="$HOME" ERGO_EXTENDED="$1" ERGO_MCG="$2" LABELS="$3" bash -euo pipefail -c '
    source scripts/prepare.sh
    docker() {
      [[ "$1 $2" == "image inspect" ]] || return 1
      echo "$LABELS"
    }
    PATCHES_HASH=abc
    verify_image_profile
  '
}
check_image 1 0 1:abc
check_image 0 0 :
check_image 0 1 0:legacy
for labels in : 0:abc 1:stale; do
  if check_image 1 0 "$labels" 2>/dev/null; then exit 1; fi
done
for legacy in 0 1; do
  if check_image 0 "$legacy" 1:abc 2>/dev/null; then exit 1; fi
done

# An extended-only patch must invalidate exactly one image.
files=(patches/engine-extended/*.patch)
[[ ${#files[@]} == 93 ]] || exit 1
printf '\n' >> "${files[0]}"
[[ "$(profile)" == "$stock" && "$(profile ERGO_MCG=1)" == "$mcg" ]] || exit 1
[[ "$(profile ERGO_EXTENDED=1)" != "$extra" ]] || exit 1
grep -Fxq "!patches/series.sh" "$root/.dockerignore"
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
