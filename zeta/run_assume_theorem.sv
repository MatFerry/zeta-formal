// run_assume_theorem: the finite-range RH properties on the full RTL, with
// every multiplier a black box under the assumption out = op1 * op2.
//
// Run it in JasperGold from zeta/ with
//
//   source run_assume_theorem.tcl
//
// The launcher analyzes the compositional filelist and this wrapper,
// applies the multiplier cutpoints, and writes the result reports.
//
// The three full ROMs must exist (python3 formal/euler_maclaurin/gen_tables.py).
//
// Top module run_assume_theorem is zeta_em_e2e at one certified grid point,
// sigma_raw = 0x8001, t_raw = 0xE227D: the neighbour of the first zero, one
// grid step off the critical line (the point of run_first_zero_neighbor.tcl;
// analytic enclosure in first-zero-neighbor/certificates.json). Its
// properties are those of the harness; the finite-range RH ones are
//
//   ap_offline_request_legal   the request is the certified grid point
//   ap_offline_completes       the evaluator answers within the cycle limit
//   ap_offline_rtl_enclosure   the RTL component lies in the certified interval
//   ap_offline_excludes_zero   |RTL component| > error bound: zeta != 0 there
//   cp_offline_result          the result is reachable
//
// The multipliers. "-bbox_m mul_tile" black-boxes the tiles and the stopat
// commands cut the twelve combinational products, so each multiplier output
// is a free value in the formal model. The modules bound below put the
// product back as an assumption, written with the operand widths and
// signedness of the RTL assignment it replaces:
//
//   limb_mul      pp[i*NT+j] = a_i * b_j, TILE_LATENCY cycles later
//                 (the generic-sim mul_tile; free in the first cycles after
//                 reset, when the RTL tile pipe also holds arbitrary values)
//   npow_s_kernel p_slnn = sig_fx * {0, lnn_q}, and u_phase (fx_mul_mod1):
//                 product = t_fx_q * lnn2pi_q
//   exp_mpf       p_mulk = yfx * consts[1], p_kln2 = kreg * consts[0],
//                 p_horner = acc * r
//   cexp_turns    p_z = lo * tbl[2pi], p_zre = z * are, p_zim = z * aim,
//                 p_tc_re / p_ts_im / p_tc_im / p_ts_re (table factor products)
//
// The tile assumption uses the expected parent operand slices. A separate
// limb-wiring proof connects those slices to the concrete tile ports.
// Analyze this file only for this run: its bind statements attach to every
// instance of these modules.

module run_assume_theorem (
    input logic        clk,
    input logic        rst_n,
    input logic [31:0] sigma_raw,
    input logic [31:0] t_raw
);
  zeta_em_e2e #(
      .SIGMA_LO(32'h0000_8001), .SIGMA_HI(32'h0000_8001),
      .T_LO(32'h000e_227d), .T_HI(32'h000e_227d),
      .SIGN_BOX(1'b0), .SYMBOLIC_BOX(1'b0), .HAS_EXPECT(1'b0), .HAS_BOX_EXPECT(1'b0),
      .CERTIFY_OFFLINE(1'b1), .CERT_COMPONENT(0), .CERT_NEGATIVE(0),
      .CERT_RTL_LO(87'h0ffff09eb27e78e4adf9d6),
      .CERT_RTL_HI(87'h0ffff1843f6964be90fade),
      .CERT_ERROR(87'h0fffeed398a8a130e7f7cd)
  ) e2e (.clk, .rst_n, .sigma_raw, .t_raw);
endmodule

module limb_mul_tile_assume #(
    parameter int unsigned NT = 2,
    parameter int unsigned TW = 32,
    parameter int unsigned TILE_LATENCY = 2,
    localparam int unsigned NPP = NT * NT
) (
    input logic                clk,
    input logic                rst_n,
    input logic [NT*TW-1:0]    a,
    input logic [NT*TW-1:0]    b,
    input logic [2*TW-1:0]     pp [0:NPP-1]
);
  logic [TILE_LATENCY-1:0][NPP-1:0][2*TW-1:0] products;
  logic [$clog2(TILE_LATENCY+1)-1:0] warm;
  always_ff @(posedge clk) begin
    for (int i = 0; i < int'(NT); i++)
      for (int j = 0; j < int'(NT); j++)
        products[0][i*NT+j] <= a[i*TW+:TW] * b[j*TW+:TW];
    for (int l = 1; l < int'(TILE_LATENCY); l++) products[l] <= products[l-1];
    if (!rst_n) warm <= '0;
    else if (warm != TILE_LATENCY) warm <= warm + 1'b1;
  end
  for (genvar k = 0; k < int'(NPP); k++) begin : gen_tile
    a_tile_product: assume property (@(posedge clk) disable iff (!rst_n)
        warm != TILE_LATENCY || pp[k] == products[TILE_LATENCY-1][k]);
  end
endmodule

module npow_mul_assume #(
    parameter int unsigned XW = 184,
    parameter int unsigned LNW = 160,
    parameter int unsigned YW = 196,
    parameter int unsigned BW = 192
) (
    input logic                          clk,
    input logic signed [XW-1:0]          sig_fx,
    input logic signed [LNW:0]           lnn_s,
    input logic signed [YW+LNW-1:0]      p_slnn,
    // u_phase (fx_mul_mod1, combinational: no clock of its own)
    input logic [63:0]                   phase_a,
    input logic [BW+7:0]                 phase_b,
    input logic [BW+71:0]                phase_product
);
  logic signed [YW+LNW-1:0] want_slnn;
  logic [BW+71:0] want_phase;
  assign want_slnn  = sig_fx * lnn_s;
  assign want_phase = phase_a * phase_b;
  a_mul_slnn: assume property (@(posedge clk) p_slnn == want_slnn);
  a_mul_phase: assume property (@(posedge clk) phase_product == want_phase);
endmodule

module exp_mul_assume #(
    parameter int unsigned XW = 184,
    parameter int unsigned CONSTW = 160
) (
    input logic                          clk,
    input logic signed [XW-1:0]          yfx,
    input logic signed [XW-1:0]          acc,
    input logic signed [XW-1:0]          r,
    input logic signed [23:0]            kreg,
    input logic signed [CONSTW-1:0]      k0,
    input logic signed [CONSTW-1:0]      k1,
    input logic signed [XW+CONSTW-1:0]   p_mulk,
    input logic signed [XW+CONSTW-1:0]   p_kln2,
    input logic signed [2*XW-1:0]        p_horner
);
  logic signed [XW+CONSTW-1:0] want_mulk, want_kln2;
  logic signed [2*XW-1:0] want_horner;
  assign want_mulk   = yfx * k1;
  assign want_kln2   = kreg * k0;
  assign want_horner = acc * r;
  a_mul_mulk: assume property (@(posedge clk) p_mulk == want_mulk);
  a_mul_kln2: assume property (@(posedge clk) p_kln2 == want_kln2);
  a_mul_horner: assume property (@(posedge clk) p_horner == want_horner);
endmodule

module cexp_mul_assume #(
    parameter int unsigned XW = 184,
    parameter int unsigned CONSTW = 160,
    parameter int unsigned LOW = 150
) (
    input logic                          clk,
    input logic [LOW-1:0]                lo,
    input logic [CONSTW-1:0]             two_pi,
    input logic signed [XW-1:0]          z,
    input logic signed [XW-1:0]          are,
    input logic signed [XW-1:0]          aim,
    input logic signed [CONSTW-1:0]      tc,
    input logic signed [CONSTW-1:0]      ts,
    input logic [LOW+CONSTW-1:0]         p_z,
    input logic signed [2*XW-1:0]        p_zre,
    input logic signed [2*XW-1:0]        p_zim,
    input logic signed [XW+CONSTW-1:0]   p_tc_re,
    input logic signed [XW+CONSTW-1:0]   p_ts_im,
    input logic signed [XW+CONSTW-1:0]   p_tc_im,
    input logic signed [XW+CONSTW-1:0]   p_ts_re
);
  logic [LOW+CONSTW-1:0] want_z;
  logic signed [2*XW-1:0] want_zre, want_zim;
  logic signed [XW+CONSTW-1:0] want_tc_re, want_ts_im, want_tc_im, want_ts_re;
  assign want_z     = lo * two_pi;
  assign want_zre   = z * are;
  assign want_zim   = z * aim;
  assign want_tc_re = tc * are;
  assign want_ts_im = ts * aim;
  assign want_tc_im = tc * aim;
  assign want_ts_re = ts * are;
  a_mul_z: assume property (@(posedge clk) p_z == want_z);
  a_mul_zre: assume property (@(posedge clk) p_zre == want_zre);
  a_mul_zim: assume property (@(posedge clk) p_zim == want_zim);
  a_mul_tc_re: assume property (@(posedge clk) p_tc_re == want_tc_re);
  a_mul_ts_im: assume property (@(posedge clk) p_ts_im == want_ts_im);
  a_mul_tc_im: assume property (@(posedge clk) p_tc_im == want_tc_im);
  a_mul_ts_re: assume property (@(posedge clk) p_ts_re == want_ts_re);
endmodule

bind limb_mul limb_mul_tile_assume #(
    .NT(NT), .TW(TW), .TILE_LATENCY(TILE_LATENCY)
) u_tile_assume (.clk, .rst_n, .a, .b, .pp);

bind npow_s_kernel npow_mul_assume #(.XW(XW), .LNW(LNW), .YW(YW), .BW(BW)) u_mul_assume (
    .clk, .sig_fx, .lnn_s(signed'({1'b0, lnn_q})), .p_slnn,
    .phase_a(t_fx_q), .phase_b(lnn2pi_q), .phase_product(u_phase.product)
);

bind exp_mpf exp_mul_assume #(.XW(XW), .CONSTW(CONSTW)) u_mul_assume (
    .clk, .yfx, .acc, .r, .kreg, .k0(consts[0]), .k1(consts[1]), .p_mulk, .p_kln2, .p_horner
);

bind cexp_turns cexp_mul_assume #(.XW(XW), .CONSTW(CONSTW), .LOW(LOW)) u_mul_assume (
    .clk, .lo, .two_pi(unsigned'(tbl[NTBL-1])), .z, .are, .aim,
    .tc(tbl[32'(hi)*2]), .ts(tbl[32'(hi)*2+1]),
    .p_z, .p_zre, .p_zim, .p_tc_re, .p_ts_im, .p_tc_im, .p_ts_re
);
