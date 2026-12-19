# Extended mul1 engine for TP4

The extended build applies 93 extra patches after the original 38 base and 17 mul1
patches. The default mul1 and legacy `--mcg` builds keep their existing patch sets
and Zig 0.17.0. The two profiles use different TP startup messages. **Run the same
image on all four ranks.** Drain requests and stop all ranks before switching.

## Use

Follow the usual weight, NFS and network setup. From the recipe root, choose one
of these commands. The first keeps prefix sharing off.

```bash
ERGO_EXTENDED=1 ./start.sh
HOST=127.0.0.1 ERGO_EXTENDED=1 ERGO_PREFIX=single-domain ./start.sh
```

Only use `single-domain` when all clients are allowed to share prompt history.
An idle slot can reuse matching tokens from an earlier request. This can change
timing across clients. API keys do not partition the cache. The option enables
prefix reuse, local KV snapshots and slot hints together, with single-row replay
disabled so the DSpark drafter can stay loaded. Use a private listener and restrict
access to that domain. The second example serves the API on loopback at
`http://127.0.0.1:8888/v1` with the default port. Keep the default causal S8
draft window of 65536, ring of
70656 and zero tap shift. The main context must be at least 65536.

With no overrides, the extended profile selects four slots of 262144 tokens,
FP8 KV, Q8 dense weights with BF16 QKV, and `TF_ERGO_PREFILL_W8A8=0`.
Keeping all 64 QKV projections in BF16 costs about 1.25 GiB per rank compared
with Q8. Check existing context, KV and prefill overrides in the environment,
`.env` and `scripts/local.sh` before starting. The original 512K × 4 memory and
performance figures do not describe this configuration.

The launcher enables constrained generation with `TF_ERGO_STRUCTURED=1`.
Required and named tools and supported strict schemas are enforced during
generation. Unsupported constraints return an error. The optional answer
reservation policy stays disabled. The template matches tool call IDs
case-sensitively in all builds.

The recipe selects Zig 0.17.1 and its AArch64 archive checksum for the extended
profile. The XGrammar v0.2.8 checkout stays unchanged. At build time the engine
verifies the pinned source digest and generates a local copy of
`grammar_functor.cc` with the repeat expansion threshold reduced from 128 to 32.
This limits expansion of long bounded strings while retaining their bounds.

To return to the original recipe, use `ERGO_EXTENDED=0 ERGO_PREFIX=off ./stop.sh`
to stop all ranks, clear any image override and restart with
`ERGO_EXTENDED=0 ERGO_PREFIX=off ./start.sh`. Check any explicit toolchain
or context settings too.

## Review map

The numeric prefixes record development order. Apply the series as a unit.
Gaps are intentional. The build records selected patch hashes in
`/opt/tensorfold/BUILD-INFO`.

| Patches | Review focus |
| --- | --- |
| 9001–9016 | Idle slot lifecycle, loader checks, per-stream GEMM workspace, TP4 scratch sizes and prefill errors |
| 9017–9030 | Masked generation, constrained tools, EOS and response boundaries, pipeline ordering and thinking budgets |
| 9031–9040 | Prefix eligibility, local KV snapshots, scheduling, strict catalogues and cache accounting |
| 9041–9049 | Per-rank observations, fault handling, build contracts, grammar compilation and single-stream cost tracking |
| 9050–9066 | DSpark ring ownership, head counters, causal attention, verification and mixed request scheduling |
| 9067–9082 | Input and layout checks, BF16 projections, warp reductions, cache tail alignment and RoCE normalization |
| 9085, 9087–9092 | Dense reconstruction, small attention weights, request validation, replay affinity and optional answer reservation |
| 9093–9096 | DSpark norm bound, Q8 rounding, rank and row checks for greedy selection, FP16 QK fallback |

## Reproduce without a cluster

Start with a clean TensorFold checkout at the recipe's `TF_REF`. Use a disposable
directory because the following loop applies the patches in place. These checks
need Bash, Git, Zig 0.17.1, Python 3 and a C++17 compiler. The numeric checks
compile code from that checkout, so use trusted sources.

```bash
set -e
recipe=$PWD
tf=/path/to/clean/TensorFold
test "$(git -C "$tf" rev-parse HEAD)" = bf1a2eb229fca83bda61125122b22c4edd5a5033
test -z "$(git -C "$tf" status --porcelain)"
bash scripts/tests/run.sh
for dir in engine engine-mul1 engine-extended; do
  for p in "$recipe"/patches/"$dir"/*.patch; do
    git -C "$tf" apply --check "$p"
    git -C "$tf" apply "$p"
  done
done
bash scripts/tests/extended/host.sh "$tf"
python3 scripts/tests/extended/numeric.py "$tf"
```

The numeric checks compare the CUDA scalar Q8 conversion with an integer
reference, exercise valid and invalid gathered rows, and compare DSpark's bound
with the actual upload calculation. They run on the CPU. For the real grammar
and JSON/SSE route tests, set `XG` to an absolute path to the pinned XGrammar
checkout with submodules and `TOKENIZER` to the Ergo `tokenizer.json` path.

```bash
export ERGO_TEST_TEMPLATE="$recipe/templates/ergo.jinja"
cd "$tf"
zig build test-grammar-ergo test-grammar-ergo-route \
  -Dxgrammar="$XG" -Dgrammar-real-tokenizer="$TOKENIZER" -j2 --summary all
```

## Hardware coverage and limits

The resulting TensorFold sources were exercised on four GB10 devices using
2.5 bpw mul1, four 256K slots, FP8 KV, DSpark, prefix reuse and W8A8 prefill
disabled. The validation used a separate launcher. On a synthetic four-request
test, each slot held 262016 input tokens. Three of four values matched on both
cold and cached reads. One value remained incorrect in both cases. Treat this
as evidence of capacity and a remaining retrieval failure. The tests do not
establish a general throughput gain or resolve every long-context error.
