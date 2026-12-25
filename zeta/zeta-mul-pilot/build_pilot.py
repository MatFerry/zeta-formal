#!/usr/bin/env python3
"""Build a guarded fixed-request product table. Run in the inner zeta/ directory.

Use --vcd with the M=2 trace from run_point.sh to rebuild the operand file.
--check regenerates all products from operands and checks the exact SV bytes.
Python 3.9+ standard library plus the repository's trace_snapshot.py for --vcd.
"""
from __future__ import annotations

import argparse
import hashlib
import sys
from dataclasses import dataclass
from pathlib import Path

HERE = Path(__file__).resolve().parent
OPERANDS = HERE / "operands.tsv"
OUTPUT = HERE / "mul_pilot.sv"
LAST = 2668
A, E, C = "u_npow.", "u_npow.u_exp.", "u_npow.u_cexp."
H = "e2e.dut."
V = "tb_point.dut.dut."


@dataclass(frozen=True)
class Site:
    name: str
    event: str
    code: int
    a: str
    b: str
    p: str
    wa: int
    wb: int
    wp: int
    signed: str
    delay: int = 0


SITES = [
    Site("slnn", A+"state", 2, A+"sig_fx", A+"lnn_q", A+"p_slnn", 120,96,228,"sU"),
    Site("phase", A+"cexp_launch", 1, A+"t_fx_q", A+"lnn2pi_q", A+"u_phase.product",64,136,200,"UU"),
    Site("mulk", E+"state",1,E+"yfx",E+"consts[1]",E+"p_mulk",120,96,216,"ss"),
    Site("kln2", E+"state",2,E+"kreg",E+"consts[0]",E+"p_kln2",24,96,216,"ss"),
    Site("horner", E+"state",3,E+"acc",E+"r",E+"p_horner",120,120,240,"ss"),
    Site("z", C+"state",1,C+"lo",C+"tbl[2048]",C+"p_z",86,96,182,"UU"),
    Site("zre", C+"state",2,C+"z",C+"are",C+"p_zre",120,120,240,"ss"),
    Site("zim", C+"state",2,C+"z",C+"aim",C+"p_zim",120,120,240,"ss"),
]
for axis, bit, word, arg in [("tc",0,"re","are"),("ts",1,"im","aim"),
                              ("tc",0,"im","aim"),("ts",1,"re","are")]:
    name = axis + "_" + word
    SITES.append(Site(name, C+"state",3,C+"tbl[{"+H+C+"hi,1'b"+str(bit)+"}]",
                      C+arg,C+"p_"+name,96,120,216,"ss"))
for tag, prefix in [("kernel", A+"u_mul."), ("outer","u_mul.")]:
    SITES.append(Site(tag, prefix+"mul_valid",1,prefix+"x",prefix+"y",
                      prefix+"p",64,64,128,"UU",4))


def require(ok, message):
    if not ok:
        raise ValueError(message)


def product(site, a, b):
    def decode(x, w, sign):
        require(0 <= x < (1 << w), f"{site.name}: operand exceeds {w} bits")
        return x - (1 << w) if sign == 's' and x >> (w-1) else x
    x = decode(a, site.wa, site.signed[0])
    y = decode(b, site.wb, site.signed[1])
    return (x*y) % (1 << site.wp)


def extract(path):
    sys.path.insert(0, "formal/em_compositional/sim")
    from trace_snapshot import Vcd
    v = Vcd(path)
    rom = [int(s, 16) for s in Path("rtl/common/fn/tables/cexp_w64.mem").read_text().splitlines()]
    require(len(rom) == 2049, "unexpected cexp ROM shape")
    edges = v.rising_edges(v.ident("tb_point.clk"),v.ident("tb_point.rst_n"))
    data = {}
    pos = 0
    age = -1
    history = {s.name: [] for s in SITES if s.delay}
    rows = {s.name: [] for s in SITES}

    def value(key, width=None):
        ident, bits = v.vars[key]
        require(width in (None,bits), f"width mismatch at {key}")
        return int(data[ident], 2)

    def operand(key, width):
        if key.startswith(C+"tbl"):
            if key.endswith("[2048]"):
                return rom[2048]
            return rom[2*value(V+C+"hi",10) + int(key[-3])]
        return value(V+key, width)

    for tick, rst in edges:
        while pos < len(v.changes) and v.changes[pos][0] < tick:
            _, ident, bits = v.changes[pos]
            data[ident] = bits
            pos += 1
        if rst == "0":
            require(age < 0,"reset during transaction")
            continue
        require(rst == "1", "unknown reset")
        age += 1
        require(value("tb_point.dut.accepted") == (age == 0),"unexpected request")
        if age == 0:
            for name,expected in [("sigma_input",0x8001),("t_input",0xe227d),
                                  ("n_input",42),("M",2),("CERTIFY_OFFLINE",1)]:
                require(value("tb_point.dut."+name) == expected, f"wrong {name}")
        for s in SITES:
            used = value(V + s.event) == s.code
            if s.delay:
                port = V+s.p[:-1]
                hist = history[s.name]
                hist.append((value(port+"in_valid"), value(V+s.a,87) % 2**64,
                             value(V+s.b,87) % 2**64))
                valid, a, b = hist[age-s.delay] if age >= s.delay else (0,0,0)
                require(used == bool(valid), f"bad valid latency {s.name} at {age}")
            if used:
                if not s.delay:
                    a, b = operand(s.a,s.wa), operand(s.b,s.wb)
                require(value(V+s.p,s.wp) == product(s,a,b),
                        f"bad signed or unsigned product at {s.name} {age}")
                rows[s.name].append((age,a,b))
        if value("tb_point.dut.out_valid"):
            require(age == LAST,"wrong response cycle")
            return rows
    raise ValueError("no response in trace")


def serialize(rows):
    return "site\tage\ta_hex\tb_hex\n" + "".join(
        f"{s.name}\t{t}\t{a:x}\t{b:x}\n" for s in SITES for t,a,b in rows[s.name])


def load():
    rows = {s.name: [] for s in SITES}
    for line in OPERANDS.read_text(encoding="ascii").splitlines()[1:]:
        site, t, a, b = line.split("\t")
        rows[site].append((int(t),int(a,16),int(b,16)))
    require(serialize(rows).encode("ascii") == OPERANDS.read_bytes(), "non-canonical operand file")
    return rows

TOP = """// Generated for Z64, N=42 and M=2. Do not mix with other ZETA_* defines.
// "guarded" uses one implication per product. A miss never restricts the operands.
// Operands and schedule are separate proof obligations. No numerical output is assumed.
`ifdef MUL_GUARDED
  `define MUL_MANT
  `define MUL_CEXP
`endif
`ifdef MUL_REAL
  `define MUL_ENABLE_PREFIX
`elsif MUL_WINDOWS
  `define MUL_ENABLE_PREFIX
`endif
module mul_pilot(input logic clk, input logic rst_n);
  localparam logic [11:0] LAST = 12'd2668;
  localparam logic [86:0] LO = 87'h0ffff09eb27e78e4adf9d6;
  localparam logic [86:0] HI = 87'h0ffff1843f6964be90fade;
  localparam logic [86:0] ERR = 87'h0fffeed398a8a130e7f7cd;
  zeta_em_e2e #(
    .SIGMA_LO(32'h00008001), .SIGMA_HI(32'h00008001),
    .T_LO(32'h000e227d), .T_HI(32'h000e227d),
    .CERTIFY_OFFLINE(1'b1), .CERT_COMPONENT(0), .CERT_NEGATIVE(0),
    .CERT_RTL_LO(LO), .CERT_RTL_HI(HI), .CERT_ERROR(ERR)
  ) e2e (.clk, .rst_n, .sigma_raw(32'h00008001), .t_raw(32'h000e227d));

  logic [11:0] age;
  always_ff @(posedge clk) begin
    if (!rst_n) age <= '0;
    else if (age <= LAST) age <= age + 1'b1;
  end

  // Finite one-request monitor. No assertion here requires a second transaction.
  ap_mul_timing: assert property (@(posedge clk) disable iff (!rst_n)
      age <= LAST |-> ((age == 0) == e2e.accepted && (age == LAST) == e2e.out_valid));

  function automatic logic [83:0] key(input logic [86:0] x);
    return {~x[83], x[82:0]};
  endfunction
  wire [86:0] real_word = e2e.z_re;
  wire certified = e2e.out_valid && e2e.offline_certificate.result_for_request &&
      !e2e.ovf && !e2e.unf && real_word[86:84] == 3'b000 && real_word[63] &&
      key(real_word) >= key(LO) && key(real_word) <= key(HI) && key(real_word) > key(ERR);
  ap_mul_first_certificate: assert property (@(posedge clk) disable iff (!rst_n)
      age == LAST |-> certified);
  cp_mul_deadline: cover property (@(posedge clk) disable iff (!rst_n)
      age == LAST && e2e.out_valid && e2e.offline_certificate.result_for_request);
"""


def word(n, x):
    return f"{n}'h{x:0{(n+3)//4}x}"


STEPS = {"horner": 21, "zre": 10, "zim": 10}


def magnitude(x, w, sign):
    return (1 << w) - x if sign == 's' and x >> (w-1) else x


def slices(s, entries, k):
    """Fit candidate windows per loop step. Ranges remain proof obligations."""
    steps = STEPS[s.name]
    require(len(entries) % steps == 0, "partial Horner loop")
    for start in range(0, len(entries), steps):
        t = entries[start][0]
        require(all(entries[start+j][0] == t+j for j in range(steps)), "unexpected stall")
    result = {}
    for i in range(steps):
        group = entries[i::steps]
        wa = max(magnitude(a, s.wa, 's').bit_length() for _, a, b in group)
        wb = max(magnitude(b, s.wb, 's').bit_length() for _, a, b in group)
        result[steps-1-i] = (max(0, wa-k), max(0, wb-k))
    return result


def window_checks(s, entries):
    n = s.name
    cnt = H + (E if n == "horner" else C) + "cnt"
    out = [chr(96) + f"""ifdef MUL_ENABLE_PREFIX
    logic [7:0] drop_a, drop_b;
    logic known_step;
    always_comb begin
      case ({cnt})"""]
    for step, (da, db) in slices(s, entries, 32).items():
        out.append(f"        {step}: {{known_step,drop_a,drop_b}} = {{1'b1,8'd{da},8'd{db}}};")
    out.append(f"""        default: {{known_step,drop_a,drop_b}} = '0;
      endcase
    end
    wire fits, ok;
    mul_prefix #(.WA(120),.WB(120),.SA(1),.SB(1),.K(32)) envelope(
      .x({H+s.a}), .y({H+s.b}), .p({H+s.p}),
      .drop_a, .drop_b, .fits, .ok);
    wire active = (age <= LAST) && used;
    wire check_now = active && known_step && fits;
    ap_window_{n}_fit: assert property (@(posedge clk) disable iff (!rst_n)
        active |-> known_step && fits);
    cp_window_{n}_use: cover property (@(posedge clk) disable iff (!rst_n) check_now);""")
    out.append(chr(96)+f"""ifdef MUL_WINDOWS
    a_window_{n}_bound: assume property (@(posedge clk) disable iff (!rst_n)
        check_now |-> ok);
"""+chr(96)+f"""else
    ap_window_{n}_bound: assert property (@(posedge clk) disable iff (!rst_n)
        check_now |-> ok);
"""+chr(96)+"endif\n"+chr(96)+"endif")
    return "\n".join(out)


def generate(rows):
    out = [TOP]
    for s in SITES:
        n = s.name
        entries = rows[n]
        ticks = [t for t,_,_ in entries]
        require(ticks and ticks == sorted(set(ticks)) and min(ticks)>=s.delay and max(ticks)<=LAST,
                f"incomplete or unordered rows for {n}")
        x,y = H+s.a,H+s.b
        ready = "1'b1"
        out.append(f"  if (1) begin : lookup_{n}")
        if s.delay:
            # Guard on the actual transaction four clocks earlier, even if a buggy
            # DUT's valid pipe fires at the wrong time. No input alignment is assumed.
            port = H+s.p[:-1]
            out.append(f"""    logic [3:0] valid;
    logic [127:0] ab [0:3];
    always_ff @(posedge clk) begin
      if (!rst_n) valid <= '0;
      else valid <= {{valid[2:0], {port}in_valid}};
      ab[0] <= {{{x}[63:0], {y}[63:0]}};
      for (int i=1; i<4; i++) ab[i] <= ab[i-1];
    end
    ap_mul_{n}_valid: assert property (@(posedge clk) disable iff (!rst_n)
        age <= LAST |-> valid[3] == {H+s.event});""")
            x,y = "ab[3][127:64]","ab[3][63:0]"
            ready = "valid[3]"
        event = H+s.event
        if n not in ("phase","outer","kernel"):
            event = f"({event} == {s.code})"
        out.append(f"""    wire used = {event};
    logic listed;
    logic [{s.wa-1}:0] a;
    logic [{s.wb-1}:0] b;
    logic [{s.wp-1}:0] p;
    always_comb begin
      case (age)""")
        for t,a,b in entries:
            p = product(s,a,b)
            out.append(f"        12'd{t}: {{listed,a,b,p}} = {{1'b1,{word(s.wa,a)},{word(s.wb,b)},{word(s.wp,p)}}};")
        out.append(f"""        default: {{listed,a,b,p}} = '0;
      endcase
    end
    wire hit = listed && used && {ready} && {x} == a && {y} == b;
    ap_mul_{n}_hit: assert property (@(posedge clk) disable iff (!rst_n)
        age <= LAST |-> (used == listed && (!used || hit)));
    cp_mul_{n}: cover property (@(posedge clk) disable iff (!rst_n) hit);
""")
        if n in STEPS:
            out.append(window_checks(s,entries))
        guard = "MUL_MANT" if s.delay else ("MUL_CEXP" if s.p.startswith(C) else "MUL_GUARDED")
        out.append(chr(96)+"ifdef "+guard+"""
    a_mul_"""+n+""": assume property (@(posedge clk) disable iff (!rst_n)
        hit |-> """+H+s.p+""" == p);
"""+chr(96)+"""elsif MUL_REAL
    ap_mul_"""+n+"""_product: assert property (@(posedge clk) disable iff (!rst_n)
        hit |-> """+H+s.p+""" == p);
"""+chr(96)+"""endif
  end""")
    out.append("endmodule\n")
    return "\n".join(out)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--vcd", type=Path)
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--rebuild", action="store_true", help="regenerate the SV from operands.tsv")
    args = parser.parse_args()
    rows = extract(args.vcd) if args.vcd else load()
    sv = generate(rows).encode("ascii")
    if args.vcd:
        OPERANDS.write_bytes(serialize(rows).encode("ascii"))
    if args.vcd or args.rebuild:
        OUTPUT.write_bytes(sv)
    else:
        require(sv == OUTPUT.read_bytes(), "SV differs from recomputed lookup contracts")
    print(f"{len(rows)} cutpoints, {sum(map(len,rows.values()))} products, SV SHA256 {hashlib.sha256(sv).hexdigest()}")
    for s in SITES:
        r = rows[s.name]
        print(f"{s.name:8} {s.wa:3} x {s.wb:3} to {s.wp:3} {s.signed} "
              f"{len(r):4} uses {len(set((a,b) for _,a,b in r)):4} distinct, "
              f"ages {r[0][0]}..{r[-1][0]}  {H+s.p}")


if __name__ == "__main__":
    main()
