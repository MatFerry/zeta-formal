#!/usr/bin/env python3
"""Reproduce the concrete tests from zeta/. Requires Verilator 5 and a C++ toolchain."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
FILES = ["-f", "formal/em_compositional/jg.f", "formal/em_compositional/e2e/zeta_em_e2e.sv",
         "sim_build/zeta_formal/rom_bind.sv", HERE/"mul_prefix.sv"]
FLAGS = ["-DZETA_EM_M=2", "-DZETA_ROM_BIND=1", "-Wno-fatal", "-Wno-lint", "-Wno-style"]
SV = HERE / "mul_pilot.sv"


def run(*cmd, env=None):
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=env)
    if p.returncode:
        sys.exit(f"{cmd[0]} failed ({p.returncode})\n{p.stdout[-2400:]}")
    return p.stdout


def replay(work, source, negative):
    obj = work / ("bad" if negative else "good")
    run("verilator", "--binary", "--timing", "--assert", "-j", "4", *FLAGS, "-DMUL_REAL",
        *FILES, source, HERE/"tb_mul_pilot.sv", "--top", "tb_mul_pilot", "--Mdir", obj)
    for seed in ([1] if negative else [1, 13, 257, 917]):
        log = run(obj/"Vtb_mul_pilot", "+verilator+rand+reset+2", f"+verilator+seed+{seed}",
                  "+verilator+error+limit+50")
        errors = [x for x in log.splitlines() if "%Error" in x]
        observed = [x for x in log.splitlines() if x.startswith("age=")]
        if len(observed) != 1 or not observed[0].startswith("age=2668 certified=1 "):
            sys.exit("Unexpected response\n" + log[:1000])
        if negative:
            if len(errors) != 2 or not all(any(name in x for x in errors)
                                          for name in ("ap_mul_slnn_hit", "ap_mul_phase_product")):
                sys.exit("Negative test failed\n" + log[:1000])
            print("Two intended faults detected (expected errors with continuation enabled)")
            print("\n".join(errors))
        elif errors:
            sys.exit("Concrete assertion failure\n" + log[:1000])
        else:
            print(f"Seed {seed}: {observed[0]}  no assertion failures")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trace", action="store_true", help="also regenerate and compare the operand trace")
    args = parser.parse_args()
    print(run(sys.executable, "-B", HERE/"source_id.py", "--check").splitlines()[0])
    print(run(sys.executable, "-B", HERE/"build_pilot.py", "--check").splitlines()[0])
    print(run("verilator", "--version").strip())
    with tempfile.TemporaryDirectory(prefix="mul-test-", dir="/tmp") as tmp:
        work = Path(tmp)
        if args.trace:
            env = {k:v for k,v in os.environ.items() if not k.startswith("ZETA_")}
            env.update(ZETA_ROM_BIND="1", ZETA_EM_M="2", ZETA_CERTIFY_OFFLINE="1",
                       ZETA_CERT_COMPONENT="0", ZETA_CERT_NEGATIVE="0",
                       ZETA_CERT_RTL_LO="87'h0ffff09eb27e78e4adf9d6",
                       ZETA_CERT_RTL_HI="87'h0ffff1843f6964be90fade",
                       ZETA_CERT_ERROR="87'h0fffeed398a8a130e7f7cd",
                       ZETA_SIM_BUILD=str(work/"vcd"), ZETA_SIM_VCD=str(work/"m2.vcd"))
            run("bash", "formal/em_compositional/sim/run_point.sh", "8001", "e227d", env=env)
            from build_pilot import extract, serialize, OPERANDS
            if serialize(extract(work/"m2.vcd")).encode("ascii") != OPERANDS.read_bytes():
                sys.exit("Concrete operands differ from the pilot table")
            print("Regenerated VCD. Operands, product bits and valid alignment matched.")
        for mode, defines, count in (("real", ["MUL_REAL"], 0), ("free", [], 0),
                                     ("mant", ["MUL_MANT"], 2), ("mant_cexp", ["MUL_MANT", "MUL_CEXP"], 9),
                                     ("windows", ["MUL_WINDOWS"], 3), ("guarded", ["MUL_GUARDED"], 14)):
            flags = [*FLAGS, *["-D"+d for d in defines], *FILES, SV]
            run("verilator", "--lint-only", "--assert", "--top", "mul_pilot", *flags)
            sv = run("verilator", "-E", *flags)
            n = len(re.findall(r"\ba_(?:mul|window)_\w+:\s*assume property", sv))
            if n != count:
                sys.exit(f"Wrong assumption count {mode}: {n}")
            print(f"Verilator lint {mode}, {n} guarded assumptions. No stopat in Verilator.")
        replay(work, SV, False)
        data = SV.read_text()
        for age, old, new in [(4, "120'h000", "120'h100"), (6, "00};", "01};")]:
            line, = [x for x in data.splitlines() if x.strip().startswith(f"12'd{age}:")]
            if line.count(old) != 1:
                sys.exit(f"Mutation target changed at {age}")
            data = data.replace(line, line.replace(old, new))
        mutant = work/"mutant.sv"
        mutant.write_text(data)
        replay(work, mutant, True)


if __name__ == "__main__":
    main()
