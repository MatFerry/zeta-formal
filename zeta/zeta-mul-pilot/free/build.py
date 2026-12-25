#!/usr/bin/env python3
"""Build a one-clock BTOR2 instance for the same finite first-result assertion."""
import argparse
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time

PILOT = Path(__file__).resolve().parents[1]
ROOT = PILOT.parent
sys.path.insert(0, str(PILOT))
sys.path.insert(0, str(ROOT / "formal/em_compositional/sim"))
from build_pilot import SITES
from state_regs import HARNESS, ROMS, SOURCES, boolean_implications

TARGET = "ap_mul_first_certificate"
PROP = re.compile(r"(?m)^[ \t]*(\w+):\s*(assert|cover|assume)\s+property\s*\((.*?)\);", re.S)
PREFIX = re.compile(r"\s*@\(posedge clk\)\s*disable iff\s*\(!rst_n\)\s*")


def select(text, negate=False):
    """Single-clock, overlapped, no past operators in any retained property."""
    def rewrite(m):
        label, kind, body = m.groups()
        if label != TARGET and kind != "assume":
            return ""
        # All enabled checks sample the pre-edge values. Encode them as
        # constraints on this frame to avoid an extra output register.
        if not PREFIX.match(body):
            raise ValueError(f"unrecognized sampling: {label}")
        expr = PREFIX.sub("", body, count=1)
        if any(s in expr for s in ["|->", "##", "|=>", "$past", "$rose"]):
            raise ValueError(f"unsupported property {label}")
        if negate and label == TARGET:
            if "|| (certified)" not in expr:
                raise ValueError("unexpected certificate guard")
            expr = expr.replace("|| (certified)", "|| (!certified)")
        return f"  always_comb begin\n    {label}: {kind} (!rst_n || ({expr}));\n  end"
    return PROP.sub(rewrite, boolean_implications(text))


def replace_one(src, old, new):
    if src.count(old) != 1:
        raise ValueError(f"expected exactly one {old!r}")
    return src.replace(old, new)


def prepare(work, mode, negate):
    work.mkdir(parents=True, exist_ok=False)
    for check in ["source_id.py", "build_pilot.py"]:
        subprocess.run([sys.executable, "-B", PILOT/check, "--check"], cwd=ROOT, check=True,
                       stdout=subprocess.DEVNULL)
    for f in SOURCES + ROMS:
        (work/f).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ROOT/f, work/f)
    src = (PILOT/"mul_pilot.sv").read_text()
    # Read values from local ROM wires. Slang cannot lower hierarchical
    # references to individual memory words.
    for name, prefix, words in [
        ("exp_mpf", "e2e.dut.u_npow.u_exp.", ["consts[0]", "consts[1]"]),
        ("cexp_turns", "e2e.dut.u_npow.u_cexp.", ["tbl[2048]", "tbl[{hi,1'b0}]", "tbl[{hi,1'b1}]"])
    ]:
        path = work/f"rtl/common/fn/{name}.sv"
        probes = []
        for i, word in enumerate(words):
            term = prefix + word.replace("{hi,", "{"+prefix+"hi,")
            if term not in src:
                raise ValueError("missing "+term)
            src = src.replace(term, prefix+f"read_{i}")
            probes.append(f"  wire [CONSTW-1:0] read_{i} = {word};\n")
        path.write_text(replace_one(path.read_text(), "endmodule", "".join(probes)+"endmodule"))
    tmp = work/HARNESS
    harness = select(tmp.read_text())
    tmp.write_text(harness)
    src = replace_one(src, "module mul_pilot(input logic clk, input logic rst_n);",
                      "module mul_pilot(input logic clk);\n"
                      "  logic rst_n = 1'b0;\n  always_ff @(posedge clk) rst_n <= 1'b1;")
    src = select(src, negate=negate)
    if src.count(TARGET+": assert") != 1:
        raise ValueError("expected one first-result assertion")
    (work/"pilot.sv").write_text(src)
    shutil.copyfile(PILOT/"mul_prefix.sv", work/"mul_prefix.sv")
    flags = {"real":"-DMUL_REAL=1", "guarded":"-DMUL_GUARDED=1",
             "mant":"-DMUL_MANT=1", "mant_cexp":"-DMUL_MANT=1 -DMUL_CEXP=1"}[mode]
    cuts = [s for s in SITES if mode=="guarded" or
            (mode in ("mant", "mant_cexp") and s.delay) or
            (mode=="mant_cexp" and s.p.startswith("u_npow.u_cexp."))]
    if len(cuts) != {"real":0, "mant":2, "mant_cexp":9, "guarded":14}[mode]:
        raise ValueError("unexpected cutpoint set")
    cmd = [
        f"read_slang --top mul_pilot -DZETA_EM_M=2 {flags} {' '.join(SOURCES)} mul_prefix.sv pilot.sv",
        "hierarchy -check -top mul_pilot", "proc", "flatten",
        "select -assert-count 1 c:ap_mul_first_certificate",
        "chformal -assert -remove t:$check c:ap_mul_first_certificate %d", "chformal -lower",
        "select -assert-count 1 t:$assert", "select -list t:$assume t:$assert"
    ]
    if cuts:
        names = " ".join("w:e2e.dut."+s.p for s in cuts)
        cmd += [f"select -assert-count {len(cuts)} "+names, "cutpoint "+names,
                f"select -assert-count {len(cuts)} t:$anyseq"]
    cmd += ["opt -fast", "memory -nomap -nordff", "opt -fast", "memory_nordff",
            "memory_map -formal t:$mem_v2 r:WR_PORTS>0 %i",
            "opt_clean", "dffunmap", "opt_clean", "check -assert", "stat", "write_btor model.btor"]
    (work/"build.ys").write_text("\n".join(cmd)+"\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["real","mant","mant_cexp","guarded"])
    parser.add_argument("work", type=Path, help="new directory for generated files")
    parser.add_argument("--negate", action="store_true", help="control run requiring a bad certificate")
    args = parser.parse_args()
    start = time.monotonic()
    prepare(args.work, args.mode, args.negate)
    with (args.work/"build.log").open("w") as log:
        proc = subprocess.run(["yosys", "-m", "slang", "-s", "build.ys"], cwd=args.work,
                              stdout=log, stderr=subprocess.STDOUT, timeout=3600)
    if proc.returncode:
        sys.exit((args.work/"build.log").read_text()[-1600:])
    model = (args.work/"model.btor").read_text()
    bads = len(re.findall(r"^\d+ bad ", model, re.M))
    constraints = len(re.findall(r"^\d+ constraint ", model, re.M))
    print(args.mode, "negated" if args.negate else "original", f"build={time.monotonic()-start:.3f}s",
          "bad", bads, "constraints", constraints, "bytes", len(model))
    print("multipliers", len(re.findall(r"^\d+ mul ", model, re.M)),
          "arrays", len(re.findall(r"^\d+ sort array ", model, re.M)))
    if " sort bitvec 0\n" in model:
        sys.exit("zero-width address in BTOR2")
    expected = {"real":0,"mant":2,"mant_cexp":9,"guarded":14}[args.mode]
    if bads != 1 or constraints != 1 + expected or " ap_mul_first_certificate " not in model:
        sys.exit("missing property or constraints")


if __name__ == "__main__":
    main()
