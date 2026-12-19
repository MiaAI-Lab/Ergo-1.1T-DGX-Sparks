#!/usr/bin/env bash
# Run from the recipe with an already patched TensorFold source directory.
set -euo pipefail
export ERGO_TEST_TEMPLATE="$(cd "$(dirname "$0")/../../.." && pwd)/templates/ergo.jinja"
cd "${1:?pass the patched TensorFold source directory}"
test "$(zig version)" = "$(cat .zig-version)"
for unit in config_test prefetch warmup attention_groups init_guard local_snapshot_test \
    rank_report_test tp_progress_test tp_guard_test argmax_guard greedy_reference_test \
    prompt_tail_test precision_test chain_test; do
  zig test "zig/src/families/ergo/$unit.zig"
done
zig test zig/build/ergo_grammar_source.zig
zig test zig/src/server/ergo_answer_room.zig
zig test --dep json -Mroot=zig/src/server/ergo_schema.zig -Mjson=zig/src/server/json.zig
zig build check-native-cuda-host -Dtarget=aarch64-linux-gnu -Dsm=121 -j2 --summary all
