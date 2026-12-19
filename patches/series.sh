# Sourced by the Docker build and the recipe's image hash calculation.
# Both callers run in a subshell or a Docker build step.
ergo_patch_series() {
  local root=$1
  shopt -s nullglob
  local base=("$root"/engine/*.patch)
  local mul1=("$root"/engine-mul1/*.patch)
  local extended=("$root"/engine-extended/*.patch)
  case "$ERGO_MCG:$ERGO_EXTENDED" in
    1:0) patches=("${base[@]}") ;;
    0:0) patches=("${base[@]}" "${mul1[@]}") ;;
    0:1)
      if (( ${#base[@]} != 38 || ${#mul1[@]} != 17 || ${#extended[@]} != 93 )); then
        echo "The extended profile requires 38 base, 17 mul1 and 93 extended patches" >&2
        return 1
      fi
      patches=("${base[@]}" "${mul1[@]}" "${extended[@]}")
      ;;
    *) echo "Invalid codebook or profile. The extended engine requires mul1." >&2; return 1 ;;
  esac
}
