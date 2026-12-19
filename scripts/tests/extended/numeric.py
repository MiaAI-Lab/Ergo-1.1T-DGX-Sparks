"""Check the patched math on a CPU, compiling snippets from a trusted TensorFold tree."""

import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent


def section(text, start, stop):
    begin = text.index(start)
    return text[begin:text.index(stop, begin)]


def check_quant(cuda, tmp):
    source = (cuda / "exl3_experts.cu").read_text()
    body = section(source.split("ergo_bf16_to_q8(", 1)[1], "const float sc = (gmax", "\n}")
    compile_and_run(tmp, "quant", {"/*EPILOGUE*/": body})


def check_merge(cuda, tmp):
    source = (cuda / "ergo/glue.cu").read_text()
    pair = section(source, "struct ArgmaxPair {", "};") + "};"
    fields = section(source.split("out_pairs[r] = ArgmaxPair{", 1)[1], "v,", "};")
    merge = section(source, "void ergo_merge_argmax_ranked(", "\n}") + "\n}"
    compile_and_run(tmp, "merge", {"/*PAIR*/": pair, "/*INIT*/": fields, "/*MERGE*/": merge})


def compile_and_run(tmp, name, snippets):
    source = (HERE / (name + ".cpp.in")).read_text()
    for marker, fragment in snippets.items():
        source = source.replace(marker, fragment)
    cpp = tmp / (name + ".cpp")
    cpp.write_text(source)
    subprocess.run([os.environ.get("CXX", "c++"), "-std=c++17", "-O2", "-ffp-contract=off",
                    "-fno-fast-math", str(cpp), "-o", str(tmp / name)], check=True)
    subprocess.run([str(tmp / name)], check=True)


def check_bound(ergo, tmp):
    loader = (ergo / "load.zig").read_text().split("pub fn uploadDense(", 1)[1]
    draft = (ergo / "dspark.zig").read_text().split("const r_lo = rk * v.local_vocab;", 1)[1]
    row = section(loader, "const scale = if (amax", "\n            }")
    radius = section(draft, "const sc: f32 = if (am", "\n                            if (n2 > max_n2)")
    source = (HERE / "bound.zig.in").read_text()
    test = tmp / "bound.zig"
    test.write_text(source.replace("//ROW", row).replace("//DSROW", radius))
    subprocess.run(["zig", "test", str(test)], check=True)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Pass the patched TensorFold source directory")
    zig = Path(sys.argv[1]).resolve() / "zig"
    with TemporaryDirectory() as directory:
        check_quant(zig / "kernels/cuda", Path(directory))
        check_merge(zig / "kernels/cuda", Path(directory))
        check_bound(zig / "src/families/ergo", Path(directory))
