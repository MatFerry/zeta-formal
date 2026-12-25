"""Turn a Verilator VCD of one e2e point into a JasperGold start state.

    python3 formal/em_compositional/sim/trace_snapshot.py VCD --before-result D
        [--state FILE] [--out FILE]

The VCD comes from run_point.sh with ZETA_SIM_VCD set. The script finds the
first result (out_valid), steps back D clock edges, and writes a SystemVerilog
wrapper, zeta_em_e2e_snapshot, around zeta_em_e2e:

  - the design's own reset is tied off and a separate snap_rst_n resets only
    a one-cycle flag, so after JasperGold's reset every register is free;
  - one assumption per state signal pins it, in the first cycle after reset,
    to the value it held just before that clock edge in the simulation. The
    list must be that of the mode the VCD was simulated in: e2e/state_regs.txt
    for the off-line certificate (the default), e2e/state_regs_point.txt for a
    plain point request (sim/state_regs.py --mode point). The header records
    the mode (// ZETA_SNAPSHOT_MODE=certificate|point), and run.tcl refuses a
    snapshot whose mode is not the run's;
  - rows 0 to M-1 of bern_table, the only table read in the last 200
    cycles, are pinned to the rows of bern.mem in every cycle. The table is
    loaded by $readmemh in an initial block, which a formal tool need not
    honour; the 200-cycle start failed at the first result cycle without
    this. Each Bernoulli handshake in the VCD is checked against the file.
    The other tables are not pinned. In the first-zero runs inv_np2_table
    is read at the accept, entries last 241 cycles before the result and
    the ROMs of u_npow (exp_mpf, cexp_turns) last 213 cycles before it at
    M = 2; at M = 50 all of them are read 6,400 or more cycles back. So of
    the committed snapshots only the M = 2 one 2000 cycles back relies on
    their initial load;
  - ap_snapshot_matches_sim asserts that the result equals the simulated
    words, and cp_snapshot_result covers it.

JasperGold then has D cycles to search instead of the whole run. run.tcl
uses the wrapper when ZETA_SNAPSHOT names it (kind e2e only).

What this shows: the continuation from one simulated state. The first
cycles are evidence from simulation, not from formal, and any signal the
simulator optimized away is reported, not guessed. ap_snapshot_matches_sim
failing means the pinned state is incomplete or the two tools disagree.
"""

import argparse
import hashlib
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
STATE = REPO / "formal/em_compositional/e2e/state_regs.txt"
BERN = REPO / "sim_build/zeta_formal/bern.mem"
MPW = 87
ELEMENT = re.compile(r"^(?P<base>.*?)((\[\d+\])+)$")


class Vcd:
    """The header, plus every value change, of a two-state Verilator VCD."""

    def __init__(self, path: Path) -> None:
        self.vars: dict[str, tuple[str, int]] = {}  # full name -> (id, width)
        self.changes: list[tuple[int, str, str]] = []  # (time, id, bits)
        scope: list[str] = []
        time = 0
        in_header = True
        with path.open() as handle:
            for raw in handle:
                line = raw.strip()
                if not line:
                    continue
                if in_header:
                    words = line.split()
                    if words[0] == "$scope":
                        scope.append(words[2])
                    elif words[0] == "$upscope":
                        scope.pop()
                    elif words[0] == "$var":
                        ident, width, name = words[3], int(words[2]), words[4]
                        self.vars[".".join([*scope, name])] = (ident, width)
                    elif words[0] == "$enddefinitions":
                        in_header = False
                    continue
                if line[0] == "#":
                    time = int(line[1:])
                elif line[0] in "01xzXZ":
                    self.changes.append((time, line[1:], line[0]))
                elif line[0] in "bB":
                    bits, ident = line[1:].split()
                    self.changes.append((time, ident, bits))
                elif line.startswith("$"):
                    continue
                else:
                    raise SystemExit(f"Unsupported VCD value line: {line[:40]}")

    def ident(self, name: str) -> str:
        if name not in self.vars:
            raise SystemExit(f"{name} is not in the VCD")
        return self.vars[name][0]

    def values_before(self, time: int, idents: set[str]) -> dict[str, str]:
        """Value of each ident after every change strictly before time."""
        values: dict[str, str] = {}
        for when, ident, bits in self.changes:
            if when >= time:
                break
            if ident in idents:
                values[ident] = bits
        return values

    def rising_edges(self, clock: str, watch: str) -> list[tuple[int, str]]:
        """Each rising clock edge, with the value of watch just before it."""
        edges, level, watched, previous, last_when = [], "0", "x", "x", -1
        for when, changed, bits in self.changes:
            if changed == clock:
                if level == "0" and bits == "1":
                    # Changes listed earlier at this time belong to the same
                    # step as the edge, so take watch's value from before it.
                    edges.append((when, previous if last_when == when else watched))
                level = bits
            if changed == watch:
                last_when, previous, watched = when, watched, bits
        return edges


def state_vars(vcd: Vcd, root: str, names: list[str]) -> tuple[list[str], list[str]]:
    """VCD signals for each state name (arrays by element), and the names not found."""
    by_base: dict[str, list[str]] = {}
    for full in vcd.vars:
        if not full.startswith(root + "."):
            continue
        relative = full[len(root) + 1 :]
        by_base.setdefault(relative, []).append(relative)
        match = ELEMENT.match(relative)
        if match:
            by_base.setdefault(match["base"], []).append(relative)
    found, missing = [], []
    for name in names:
        hits = sorted(set(by_base.get(name, [])))
        if hits:
            found.extend(hits)
        else:
            missing.append(name)
    return sorted(set(found)), missing


def check_bern(vcd: Vcd, root: str, clock: str, until: int, bern: list[int]) -> int:
    """Check every Bernoulli handshake up to time until against the file rows.

    At each rising edge with bern_valid and bern_ready high just before it,
    bern_data must equal row bern_count of the file. Returns the number of
    handshakes.
    """
    names = {
        name: vcd.ident(f"{root}.{name}")
        for name in ("bern_valid", "bern_ready", "bern_data", "bern_count")
    }
    wanted = set(names.values())
    edges = [
        when for when, _ in vcd.rising_edges(vcd.ident(clock), names["bern_valid"]) if when <= until
    ]
    current: dict[str, str] = {}
    seen, position = 0, 0
    for edge in edges:
        # Values after every change strictly before the edge's time step.
        while position < len(vcd.changes) and vcd.changes[position][0] < edge:
            _, ident, bits = vcd.changes[position]
            if ident in wanted:
                current[ident] = bits
            position += 1
        if current.get(names["bern_valid"]) == "1" and current.get(names["bern_ready"]) == "1":
            row = int(current[names["bern_count"]], 2)
            data = int(current[names["bern_data"]], 2)
            if row >= len(bern) or data != bern[row]:
                raise SystemExit(f"bern_data at time {edge} is not row {row} of the bern.mem given")
            seen += 1
    return seen


def literal(bits: str, width: int) -> str:
    if set(bits) - {"0", "1"}:
        raise SystemExit(f"Non-binary value {bits[:20]} in the snapshot")
    return f"{width}'h{int(bits, 2):0{(width + 3) // 4}x}"


def read_rows(path: Path, width: int) -> list[int]:
    """The words of a $readmemh file: one hex word per line, // comments."""
    rows = []
    for number, raw in enumerate(path.read_text().splitlines(), 1):
        text = raw.split("//")[0].strip().replace("_", "")
        if not text:
            continue
        if text.startswith("@") or not re.fullmatch(r"[0-9a-fA-F]+", text):
            raise SystemExit(f"{path}:{number}: expected one hex word, got {raw.strip()[:40]!r}")
        value = int(text, 16)
        if value >> width:
            raise SystemExit(f"{path}:{number}: word wider than {width} bits")
        rows.append(value)
    return rows


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("vcd", type=Path)
    parser.add_argument(
        "--before-result",
        type=int,
        required=True,
        metavar="D",
        help="clock edges between the snapshot and the first result",
    )
    parser.add_argument("--root", default="tb_point.dut", help="VCD scope of zeta_em_e2e")
    parser.add_argument("--clock", default="tb_point.clk")
    parser.add_argument("--state", type=Path, default=STATE)
    parser.add_argument(
        "--bern", type=Path, default=BERN, help="the bern.mem the simulation loaded (gen_tables.py)"
    )
    parser.add_argument(
        "--out", type=Path, default=REPO / "sim_build/zeta_compositional/snapshot.sv"
    )
    args = parser.parse_args()
    if args.before_result < 1:
        raise SystemExit("--before-result must be at least 1")

    state_text = args.state.read_text()
    first = state_text.splitlines()[0] if state_text else ""
    if "point mode" in first:
        mode = "point"
    elif "certificate mode" in first:
        mode = "certificate"
    else:
        raise SystemExit(
            f"{args.state}: the first line does not name the mode (sim/state_regs.py writes it)"
        )
    state_md5 = hashlib.md5(state_text.encode()).hexdigest()
    names = [
        line.strip()
        for line in state_text.splitlines()
        if line.strip() and not line.startswith("#")
    ]
    vcd = Vcd(args.vcd)
    signals, missing = state_vars(vcd, args.root, names)
    if missing:
        sys.stderr.write("State signals missing from the VCD (optimized away or renamed):\n")
        sys.stderr.write("".join(f"  {name}\n" for name in missing))
        return 1

    edges = vcd.rising_edges(vcd.ident(args.clock), vcd.ident(f"{args.root}.out_valid"))
    result_index = next((index for index, (_, valid) in enumerate(edges) if valid == "1"), None)
    if result_index is None:
        raise SystemExit("No result in the VCD")
    snap_index = result_index - args.before_result
    if snap_index < 1:
        raise SystemExit(f"The result is only {result_index} edges into the VCD")
    snap_time, result_time = edges[snap_index][0], edges[result_index][0]

    idents = {vcd.vars[f"{args.root}.{name}"][0] for name in signals}
    words = {f"{args.root}.{name}" for name in ("z_re", "z_im")}
    result = vcd.values_before(result_time, {vcd.ident(name) for name in words})
    z_re = literal(result[vcd.ident(f"{args.root}.z_re")], 87)
    z_im = literal(result[vcd.ident(f"{args.root}.z_im")], 87)
    values = vcd.values_before(snap_time, idents)

    m_name = "dut.m_q"
    if m_name not in signals:
        raise SystemExit(f"{m_name} is not a state signal; cannot record ZETA_EM_M")
    em_m = int(values[vcd.vars[f"{args.root}.{m_name}"][0]], 2)

    # The Bernoulli rows the result reads, from the file the simulation read.
    bern = read_rows(args.bern, MPW)
    if not 1 <= em_m <= len(bern):
        raise SystemExit(f"ZETA_EM_M={em_m} needs {em_m} rows; {args.bern} has {len(bern)}")
    bern_seen = check_bern(vcd, args.root, args.clock, edges[result_index][0], bern)

    digest = hashlib.md5(args.vcd.read_bytes()).hexdigest()
    bern_digest = hashlib.md5(args.bern.read_bytes()).hexdigest()
    lines = [
        "// Generated by formal/em_compositional/sim/trace_snapshot.py; do not edit.",
        f"// VCD {args.vcd.name} (md5 {digest}), scope {args.root}.",
        f"// ZETA_EM_M={em_m}",
        f"// ZETA_SNAPSHOT_MODE={mode}",
        f"// State list {args.state.name} (md5 {state_md5}).",
        f"// State just before the clock edge at time {snap_time}, edge {snap_index} of the VCD;",
        f"// the first result follows {args.before_result} edges later (time {result_time}).",
        f"// {len(signals)} state signals pinned. Simulated result z_re={z_re} z_im={z_im}.",
        f"// bern_table rows 0..{em_m - 1} pinned in every cycle from {args.bern.name} "
        f"(md5 {bern_digest}); {bern_seen} Bernoulli handshake(s) of the VCD match it.",
        "module zeta_em_e2e_snapshot (",
        "    input logic clk,",
        "    input logic snap_rst_n,",
        "    input logic [31:0] sigma_raw,",
        "    input logic [31:0] t_raw",
        ");",
        "  zeta_em_e2e e2e (.clk, .rst_n(1'b1), .sigma_raw, .t_raw);",
        "",
        "  // High in the first cycle after reset only. The initializer serves tools",
        "  // that start without a reset sequence.",
        "  logic first = 1'b1;",
        "  always_ff @(posedge clk) first <= !snap_rst_n;",
        "",
    ]
    for index, name in enumerate(signals):
        ident, width = vcd.vars[f"{args.root}.{name}"]
        if ident not in values:
            raise SystemExit(f"{name} has no value before time {snap_time}")
        lines.append(f"  a_snap_{index}: assume property (@(posedge clk) disable iff (!snap_rst_n)")
        lines.append(f"      !first || e2e.{name} == {literal(values[ident], width)});")
    lines += [
        "",
        "  // bern_table is loaded by $readmemh in an initial block and never",
        "  // written; these hold its rows whether or not the tool loads the file.",
    ]
    for row in range(em_m):
        lines.append(f"  a_bern_{row}: assume property (@(posedge clk) disable iff (!snap_rst_n)")
        lines.append(f"      e2e.bern_table[{row}] == {MPW}'h{bern[row]:0{(MPW + 3) // 4}x});")
    lines += [
        "",
        "  ap_snapshot_matches_sim: assert property (@(posedge clk) disable iff (!snap_rst_n)",
        f"      !e2e.out_valid || (e2e.z_re == {z_re} && e2e.z_im == {z_im}));",
        "  cp_snapshot_result: cover property (@(posedge clk) disable iff (!snap_rst_n)",
        "      e2e.out_valid);",
        "endmodule",
    ]
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text("\n".join(lines) + "\n")
    print(
        f"snapshot at time {snap_time} (edge {snap_index}), result at time {result_time} "
        f"(edge {result_index}), {len(signals)} signals, {em_m} bern_table rows "
        f"({bern_seen} handshakes checked) -> {args.out}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
