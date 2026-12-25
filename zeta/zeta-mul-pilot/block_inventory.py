#!/usr/bin/env python3
"""Inventory hierarchical, pre-techmap RTL with Yosys + slang. No formal run."""

import argparse
from collections import Counter
import csv
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile


EM = "euler_maclaurin_top"
FILELIST = "formal/em_compositional/jg.f"
TABLES = "rtl/common/fn/tables/"
Z64 = dict(LIMBS=1, PHW=96, FG=88, CONSTW=96, TERMS=22, CTERMS=11,
           EXP_ROM=TABLES+"expln_w64_exp.mem", CEXP_ROM=TABLES+"cexp_w64.mem")
Z128 = dict(EXP_ROM=TABLES+"expln_w128_exp.mem", CEXP_ROM=TABLES+"cexp_w128.mem")
RS64 = dict(EXP_ROM=Z64["EXP_ROM"], CEXP_ROM=Z64["CEXP_ROM"],
            THETA_FX_ROM=TABLES+"theta_w64_fx.mem", THETA_MPF_ROM=TABLES+"theta_w64_mpf.mem",
            EXP_ROM2=Z128["EXP_ROM"], LN_ROM2=TABLES+"expln_w128_ln.mem",
            RSCK_ROM=TABLES+"rsck_w64.mem")
DEMO = [
    ("em64", EM, Z64, []),
    ("em64_tilecut", EM, Z64, ["mul_tile"]),
    ("em64_ctrl", EM, Z64, ["npow_s_kernel", "mpf_mul", "mpf_add"]),
    ("em128", EM, Z128, []),
    ("rs64", "rs_z_unit", RS64, []),
]
LOCAL = "instances blackboxes ff_bits rw_bits ro_bits rd_ports wr_ports mux_bits shift_var divmod mul_var mul_rom mul_lit mul_xz pairs".split()
TREE = "instances blackboxes ff_bits rw_bits ro_bits mul_var mul_rom mul_lit mul_xz pairs".split()
FIELDS = ["case", "path", "module", "source", "port_bits", "shapes"] + LOCAL + ["tree_"+k for k in TREE]
REG = {"$ff", "$dff", "$adff", "$sdff", "$aldff", "$dffe", "$adffe", "$aldffe",
       "$sdffe", "$sdffce", "$dffsr", "$dffsre", "$dlatch", "$adlatch", "$dlatchsr", "$sr"}
SHIFT = {"$shl", "$sshl", "$shr", "$sshr", "$shift", "$shiftx"}
LITERAL = {"0", "1"}


def flag(value):
    return bool(int(str(value), 2))


def bits(bus):
    # Repeated sign bits are a single net. This is not a rank or entropy test.
    return {b for b in bus if isinstance(b, int)}


def memid(cell):
    return cell["parameters"]["MEMID"].lstrip("\\")


def inventory(module):
    """Direct resources only. Child instances are accounted for in walk()."""
    count = Counter(instances=1)
    attrs = module["attributes"]
    count["blackboxes"] = int(any(flag(attrs.get(k, 0)) for k in ("blackbox", "whitebox")))
    cells = module.get("cells", {}).values()
    writes = {memid(c) for c in cells if c["type"] in ("$memwr", "$memwr_v2")}
    init = {memid(c) for c in cells if c["type"] in ("$meminit", "$meminit_v2")}
    for name, mem in module.get("memories", {}).items():
        count["rw_bits" if name in writes else "ro_bits"] += mem["width"] * mem["size"]

    fixed = set()
    for c in cells:
        t, w = c["type"], c["connections"]
        if t in ("$mem", "$mem_v2", "$macc", "$macc_v2") or t.startswith("$_"):
            raise ValueError(f"{t} is already lowered. Use pre-memory_collect, pre-techmap JSON.")
        if t in ("$memrd", "$memrd_v2"):
            count["rd_ports"] += 1
            if (memid(c) in init - writes and not flag(c["parameters"]["CLK_ENABLE"])
                    and w["EN"] == ["1"] and set(w["ADDR"]) <= LITERAL):
                fixed.update(bits(w["DATA"]))
        elif t in ("$memwr", "$memwr_v2"):
            count["wr_ports"] += 1
        elif t in REG:
            count["ff_bits"] += len(w["Q"])
        elif t in ("$mux", "$pmux", "$bmux"):
            count["mux_bits"] += len(w["Y"])
        elif t in SHIFT and bits(w["B"]):
            count["shift_var"] += 1
        elif t in ("$div", "$divfloor", "$mod", "$modfloor"):
            count["divmod"] += 1

    shapes = Counter()
    for c in cells:
        if c["type"] != "$mul":
            continue
        a, b = (c["connections"][k] for k in ("A", "B"))
        aa, bb = bits(a), bits(b)
        if {"x", "z"}.intersection(a + b):
            kind = "xz"
        elif not aa or not bb:
            kind = "lit"
        elif aa <= fixed or bb <= fixed:
            kind = "rom"
        else:
            kind = "var"
            count["pairs"] += len(aa - fixed) * len(bb - fixed)
        count["mul_" + kind] += 1
        # Port widths are kept even for literals. Pairs use distinct nets only.
        shapes[f"{kind}:{len(a)}x{len(b)}"] += 1
    labels = ",".join(f"{key}*{n}" for key, n in sorted(shapes.items()))
    return count, labels


def walk(modules, case, top, writer):
    """Memoize each definition, then emit one row per instance in postorder."""
    cache = {}

    def visit(name, path):
        module = modules[name]
        if name not in cache:
            children = []
            for inst, c in sorted(module.get("cells", {}).items()):
                if c["type"] in modules:
                    children.append((inst, c["type"]))
                elif not c["type"].startswith("$"):
                    raise ValueError(f"Unknown cell {c['type']} under {path}. Supply blackbox definitions.")
            local, shapes = inventory(module)
            cache[name] = local, shapes, children
        local, shapes, children = cache[name]
        totals = local.copy()
        for inst, child in children:
            totals.update(visit(child, path+"."+inst))
        writer.writerow([case, path, name.split("$"+top+".")[0],
                         module["attributes"].get("src", ""),
                         sum(len(p["bits"]) for p in module["ports"].values()), shapes]
                        + [local[k] for k in LOCAL] + [totals[k] for k in TREE])
        return totals

    return visit(top, top)


def safe(value, identifier=False):
    pattern = r"[A-Za-z_]\w*" if identifier else r"[\w./+-]+"
    if not re.fullmatch(pattern, value) or value.startswith("-"):
        raise ValueError(f"Unsupported Yosys token {value!r}. Use a trusted .f or --json for complex options.")
    return value


def elaborate(root, filelist, top, params, boxes):
    args = ["read_slang", "--keep-hierarchy", "--top", safe(top, True)]
    for name, value in params.items():
        value = str(value)
        if not re.fullmatch(r"-?\d+", value):
            value = '"' + safe(value) + '"'
        args += ["-G", safe(name, True)+"="+value]
    for box in boxes:
        args += ["--blackboxed-module", safe(box, True)]
    args += ["-f", safe(filelist)]
    with tempfile.TemporaryDirectory(prefix="block-inventory-") as tmp:
        target = Path(tmp).resolve() / "design.json"
        if any(c in str(target) for c in '";\n'):
            raise ValueError("Unsupported TMPDIR path")
        command = " ".join(args) + f'; opt -fast; wreduce; opt_clean; write_json "{target}"'
        subprocess.run(["yosys", "-m", "slang", "-Q", "-T", "-q", "-p", command],
                       check=True, cwd=root)
        with target.open() as stream:
            return json.load(stream)["modules"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--demo", action="store_true", help="five zeta RTL profiles")
    mode.add_argument("--top", help="name of the custom RTL or JSON top module")
    parser.add_argument("--root", type=Path, default=Path.cwd(), help="RTL working directory")
    parser.add_argument("-f", "--filelist", default=FILELIST, help="trusted slang file list relative to root")
    parser.add_argument("-G", dest="params", action="append", default=[], metavar="NAME=VALUE",
                        help="integer or unquoted string override, repeat as needed")
    parser.add_argument("--blackbox", action="append", default=[], help="module name to exclude, repeatable")
    parser.add_argument("--json", type=Path, help="existing pre-techmap Yosys write_json output")
    parser.add_argument("--out", type=Path, required=True, help="destination .tsv")
    a = parser.parse_args()
    if (a.demo or a.json) and (a.params or a.blackbox or a.filelist != FILELIST):
        parser.error("RTL options only apply to custom RTL elaboration")
    if a.demo and a.json:
        parser.error("--json requires --top")
    if any("=" not in p for p in a.params):
        parser.error("Expected -G NAME=VALUE")
    params = dict(p.split("=", 1) for p in a.params)
    cases = DEMO if a.demo else [(a.top, a.top, params, a.blackbox)]
    a.out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=a.out.parent) as tmp:
        target = Path(tmp) / "inventory.tsv"
        with target.open("w", newline="") as stream:
            writer = csv.writer(stream, delimiter="\t", lineterminator="\n")
            writer.writerow(FIELDS)
            for case, top, params, boxes in cases:
                if a.json:
                    with a.json.open() as source:
                        modules = json.load(source)["modules"]
                else:
                    modules = elaborate(a.root, a.filelist, top, params, boxes)
                totals = walk(modules, case, top, writer)
                print(case, *(f"{k}={totals[k]}" for k in TREE))
                del modules
        os.replace(target, a.out)


if __name__ == "__main__":
    main()
