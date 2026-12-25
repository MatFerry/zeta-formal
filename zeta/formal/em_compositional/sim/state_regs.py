"""List the state of the e2e harness: every flip-flop and written array.

    python3 formal/em_compositional/sim/state_regs.py [--mode certificate|point] [--out FILE]

trace_snapshot.py pins exactly these signals when it turns a simulation
state into a JasperGold start state, so the list must name every register of
the design JasperGold elaborates. The list is derived, not hand-written:
yosys-slang elaborates zeta_em_e2e (the sources of run.tcl kind e2e, no
bound checkers) in one of two modes, and every
public net that carries a flip-flop output, plus every array with a write
port, is listed. Read-only arrays (the $readmemh ROMs) are constants and are
not listed. Names are hierarchical paths relative to zeta_em_e2e, one per
line. Rerun after an RTL change; trace_snapshot.py refuses a VCD in which a
listed signal is missing.

The modes elaborate different registers, so each has its own list:
  certificate (default, e2e/state_regs.txt): the off-line certificate block
      enabled, as run_first_zero_neighbor_snapshot.tcl runs it;
  point (e2e/state_regs_point.txt): one plain point request
      (ZETA_ONE_REQUEST=1), as the word jobs of a path plan run it
      (rh_path_plan.py --word-proof snapshot).

Needs yosys with the slang plugin (OSS CAD Suite). yosys-slang does not
accept |->, so a temporary copy of the harness rewrites each implication as
!(a) || (b); the RTL itself is not touched.
"""

import argparse
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

REPO = Path(__file__).resolve().parents[3]
HARNESS = "formal/em_compositional/e2e/zeta_em_e2e.sv"
SOURCES = [
    "rtl/common/prim/lzc.sv",
    "rtl/common/prim/skid_buffer.sv",
    "rtl/arch/generic-sim/mul_tile.sv",
    "rtl/common/mp/limb_mul.sv",
    "rtl/common/mp/limb_shift.sv",
    "rtl/common/mp/limb_addsub.sv",
    "rtl/common/mp/mpf_mul.sv",
    "rtl/common/mp/mpf_add.sv",
    "rtl/common/fx/fx_mul_mod1.sv",
    "rtl/common/fn/exp_mpf.sv",
    "rtl/common/fn/cexp_turns.sv",
    "rtl/common/zeta/npow_s_kernel.sv",
    "rtl/common/zeta/euler_maclaurin_top.sv",
    "formal/euler_maclaurin/mpf_magnitude.sv",
    HARNESS,
]
ROMS = [
    "rtl/common/fn/tables/expln_w64_exp.mem",
    "rtl/common/fn/tables/cexp_w64.mem",
    "sim_build/zeta_formal/entries_released.mem",
    "sim_build/zeta_formal/inv_np2.mem",
    "sim_build/zeta_formal/bern.mem",
]
# A legal off-line request at one point. The values do not change the
# register set; the certificate defines add the certificate block.
POINT_DEFINES = [
    "-DZETA_SIGMA_LO=32'h00008001",
    "-DZETA_SIGMA_HI=32'h00008001",
    "-DZETA_T_LO=32'h000e227d",
    "-DZETA_T_HI=32'h000e227d",
]
ONE_REQUEST_DEFINES = [*POINT_DEFINES, "-DZETA_ONE_REQUEST=1"]
DEFINES = [
    *POINT_DEFINES,
    "-DZETA_CERTIFY_OFFLINE=1",
    "-DZETA_CERT_COMPONENT=0",
    "-DZETA_CERT_NEGATIVE=0",
    "-DZETA_CERT_RTL_LO=87'h0ffff09eb27e78e4adf9d6",
    "-DZETA_CERT_RTL_HI=87'h0ffff1843f6964be90fade",
    "-DZETA_CERT_ERROR=87'h0fffeed398a8a130e7f7cd",
]
PROPERTY = re.compile(r"property\s*\(")
PREFIX = re.compile(r"\s*@\(posedge clk\)\s*(disable iff\s*\(!rst_n\)\s*)?")


def boolean_implications(text: str) -> str:
    """Rewrite 'property (<clocking> a |-> b)' as 'property (<clocking> !(a) || (b))'."""
    out, index = [], 0
    while match := PROPERTY.search(text, index):
        out.append(text[index : match.end()])
        end, depth = match.end(), 1
        while depth:
            depth += {"(": 1, ")": -1}.get(text[end], 0)
            end += 1
        body = text[match.end() : end - 1]
        if "|->" in body:
            prefix = PREFIX.match(body)
            head_end = prefix.end() if prefix else 0
            antecedent, consequent = body[head_end:].split("|->", 1)
            body = f"{body[:head_end]}!({antecedent.strip()}) || ({consequent.strip()})"
        out.append(body + ")")
        index = end
    out.append(text[index:])
    return "".join(out)


def state_names(netlist: dict[str, Any]) -> list[str]:
    module = netlist["modules"]["zeta_em_e2e"]
    q_bits = {
        bit
        for cell in module["cells"].values()
        if "dff" in cell["type"]
        for bit in cell["connections"]["Q"]
        if isinstance(bit, int)
    }
    names = set()
    covered: set[int] = set()
    for name, net in module["netnames"].items():
        if name.startswith("$") or net.get("hide_name"):
            continue
        hits = {bit for bit in net["bits"] if isinstance(bit, int) and bit in q_bits}
        if hits:
            names.add(name)
            covered |= hits
    if covered != q_bits:
        raise SystemExit(f"{len(q_bits - covered)} flip-flop bits have no public name")
    for cell in module["cells"].values():
        if cell["type"].startswith("$memwr"):
            names.add(cell["parameters"]["MEMID"].lstrip("\\"))
    return sorted(names)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--mode", choices=("certificate", "point"), default="certificate")
    parser.add_argument(
        "--out", type=Path, help="default e2e/state_regs.txt, or state_regs_point.txt in point mode"
    )
    parser.add_argument("--yosys", default=shutil.which("yosys") or "yosys")
    args = parser.parse_args()
    defines = DEFINES if args.mode == "certificate" else ONE_REQUEST_DEFINES
    if args.out is None:
        args.out = (
            REPO
            / "formal/em_compositional/e2e"
            / ("state_regs.txt" if args.mode == "certificate" else "state_regs_point.txt")
        )
    for rom in ROMS:
        if not (REPO / rom).is_file():
            raise SystemExit(
                f"Missing {rom}. Run python3 formal/euler_maclaurin/gen_tables.py first."
            )
    # yosys file arguments cannot contain spaces, so work in a copy.
    with tempfile.TemporaryDirectory(prefix="zeta_state_regs_") as work_dir:
        work = Path(work_dir)
        for path in SOURCES + ROMS:
            (work / path).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(REPO / path, work / path)
        harness = work / HARNESS
        harness.write_text(boolean_implications(harness.read_text()))
        script = work / "state.ys"
        script.write_text(
            f"read_slang --top zeta_em_e2e {' '.join(defines)} {' '.join(SOURCES)}\n"
            "hierarchy -top zeta_em_e2e\nproc\nflatten\nopt_clean\nwrite_json state.json\n"
        )
        run = subprocess.run(
            [args.yosys, "-m", "slang", "-q", "-l", "state.log", "state.ys"],
            cwd=work,
            capture_output=True,
            text=True,
            check=False,
        )
        if run.returncode != 0:
            sys.stderr.write(
                (work / "state.log").read_text()[-3000:]
                if (work / "state.log").exists()
                else run.stderr
            )
            return 1
        names = state_names(json.loads((work / "state.json").read_text()))
    header = [
        "# State of zeta_em_e2e ("
        + (
            "off-line certificate mode"
            if args.mode == "certificate"
            else "point mode, one request, no certificate block"
        )
        + "): flip-flops and written arrays.",
        "# Generated by formal/em_compositional/sim/state_regs.py; do not edit.",
    ]
    args.out.write_text("\n".join(header + names) + "\n")
    print(f"{len(names)} state signals written to {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
