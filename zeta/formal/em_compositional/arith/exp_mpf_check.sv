// exp_mpf against the algorithm of host/zetafpga/golden/expln.py, with its
// three wide products abstracted.
//
// The products p_mulk = yfx * (1/ln2), p_kln2 = k * ln2 and
// p_horner = acc * r are cut (JasperGold stopat, yosys cutpoint), so they are
// free values and no multiplier is in the formal model. The checker records,
// for each multiply, the operands the RTL used and the product it got. When
// the result comes out it replays the Python algorithm (exp_mpf, exp_fx,
// _round_norm) using those same products and asserts:
//
//   ap_exp_mulk_operand     the RTL multiplied the y the algorithm computes;
//   ap_exp_kln2_operand     ... the k the algorithm computes;
//   ap_exp_horner_operands  ... and, at every Horner step, its acc and r;
//   ap_exp_horner_steps     with TERMS-1 Horner steps (none on early paths);
//   ap_exp_result           and returned the algorithm's word and flags.
//
// Since the products are shared and otherwise free, this holds for every
// multiplier: with a correct one (mul_tile / limb_mul jobs, or `*`), the RTL
// computes exactly the algorithm. Widths: the reference keeps the RTL's
// truncations of k (24 bits), r and acc (XW bits) and of the normalized
// candidate (WIDTH + 2 bits). The Python model has unbounded integers; that
// these truncations lose nothing for real products is not proved here.
//
// Properties are Boolean and arrays packed, so the yosys-slang flow in ../oss
// reads this file unchanged.
`ifndef ZETA_EXP_W
  `define ZETA_EXP_W 64
`endif

module exp_mpf_checker #(
    parameter int unsigned WIDTH = 64,
    parameter int unsigned EXPW = 20,
    parameter int unsigned FG = 88,
    parameter int unsigned CONSTW = 96,
    parameter int unsigned TERMS = 22,
    parameter string CONSTS_ROM = "",
    localparam int unsigned MPW = WIDTH + EXPW + 3,
    localparam int unsigned XW = FG + 32,
    localparam int unsigned STEPS = TERMS - 1
) (
    input logic clk,
    input logic rst_n,
    input logic [17:0] enum_codes,
    input logic [2:0] state,
    input logic in_valid,
    input logic in_ready,
    input logic fx_mode,
    input logic [MPW-1:0] x,
    input logic signed [XW-1:0] yfx_in,
    input logic signed [XW-1:0] yfx,
    input logic signed [23:0] kreg,
    input logic signed [XW-1:0] acc,
    input logic signed [XW-1:0] r,
    input logic signed [XW+CONSTW-1:0] p_mulk,
    input logic signed [XW+CONSTW-1:0] p_kln2,
    input logic signed [2*XW-1:0] p_horner,
    input logic out_valid,
    input logic [MPW-1:0] result,
    input logic ovf,
    input logic unf
);
  // Copy of exp_mpf's state_e. ap_exp_enum_in_sync catches a change.
  localparam logic [2:0] IDLE = 3'd0, MULK = 3'd1, REDK = 3'd2, HORNER = 3'd3,
                         NORM = 3'd4, EMIT = 3'd5;
  localparam int unsigned SIGN_B = WIDTH + EXPW;
  localparam int unsigned ZERO_B = WIDTH + EXPW + 1;
  localparam int unsigned SPEC_B = WIDTH + EXPW + 2;
  localparam int EMAX = (1 << (EXPW - 1)) - 1;
  localparam int EMIN = -(1 << (EXPW - 1));
  localparam logic [MPW-1:0] ONE = {3'b000, EXPW'(1), 1'b1, {(WIDTH-1){1'b0}}};
  localparam logic [MPW-1:0] SPECIAL_POS = {3'b100, {(EXPW+WIDTH){1'b0}}};
  localparam logic [MPW-1:0] ZERO_POS = {3'b010, {(EXPW+WIDTH){1'b0}}};

  // The checker reads the constants itself: [0] = ln2, [1] = 1/ln2, [2+j] = 1/j!.
  logic signed [CONSTW-1:0] rom [0:TERMS+1];
  initial $readmemh(CONSTS_ROM, rom);
  logic [TERMS-1:0][CONSTW-1:0] invfact;
  for (genvar j = 0; j < int'(TERMS); j++) begin : gen_invfact
    assign invfact[j] = rom[j+2];
  end
  logic signed [CONSTW-1:0] ln2c;
  assign ln2c = rom[0];

  // ---- record one request ------------------------------------------------------
  logic busy, fx_q;
  logic [MPW-1:0] x_q;
  logic signed [XW-1:0] yfx_in_q, mulk_y, horner_r;
  logic signed [23:0] kln2_k;
  logic signed [XW+CONSTW-1:0] mulk_p, kln2_p;
  logic [STEPS-1:0][XW-1:0] horner_acc;
  logic [STEPS-1:0][2*XW-1:0] horner_p;
  logic [STEPS-1:0] horner_r_same;
  logic [7:0] steps;
  logic accepted;
  assign accepted = in_valid && in_ready;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      busy  <= 1'b0;
      steps <= '0;
    end else begin
      // A new request can be accepted in the cycle the previous result
      // comes out; the properties sample the previous request's records.
      if (out_valid) busy <= 1'b0;
      if (accepted) begin
        busy     <= 1'b1;
        fx_q     <= fx_mode;
        x_q      <= x;
        yfx_in_q <= yfx_in;
        steps    <= '0;
      end
      if (state == MULK) begin
        mulk_y <= yfx;
        mulk_p <= p_mulk;
      end
      if (state == REDK) begin
        kln2_k <= kreg;
        kln2_p <= p_kln2;
      end
      if (state == HORNER && steps < 8'(STEPS)) begin
        horner_acc[steps] <= acc;
        horner_p[steps] <= p_horner;
        // r does not change during the loop; record it at the first step
        // and whether it stayed the same at the others.
        if (steps == 0) horner_r <= r;
        horner_r_same[steps] <= steps == 0 || r == horner_r;
      end
      if (state == HORNER && !accepted) steps <= steps + 8'd1;
    end
  end

  // ---- the algorithm, replayed on the recorded products ----------------------------
  typedef struct packed {
    logic early;
    logic signed [XW-1:0] y;
    logic signed [23:0] k;
    logic signed [XW-1:0] r;
    logic [STEPS-1:0][XW-1:0] acc;
    logic [MPW-1:0] word;
    logic ovf;
    logic unf;
  } ref_t;

  function automatic ref_t reference(
      input logic fxm,
      input logic [MPW-1:0] xi,
      input logic signed [XW-1:0] yi,
      input logic signed [XW+CONSTW-1:0] pk,
      input logic signed [XW+CONSTW-1:0] pl,
      input logic [STEPS-1:0][2*XW-1:0] ph
  );
    ref_t o;
    logic signed [XW+CONSTW:0] p_round;
    logic signed [XW-1:0] a;
    logic signed [XW:0] one_fg;
    logic [WIDTH+1:0] t;
    logic [WIDTH:0] mant;
    logic signed [24:0] e;
    int s;
    logic [XW-1:0] mag;
    o = '0;
    // exp_mpf: MPF input to fixed point, with the early exits.
    if (fxm) begin
      if (yi == 0) begin
        o.early = 1'b1; o.word = ONE;
      end else if (yi >= (XW'(1) <<< (FG + 21))) begin
        o.early = 1'b1; o.word = SPECIAL_POS; o.ovf = 1'b1;
      end else if (yi <= -(XW'(1) <<< (FG + 21))) begin
        o.early = 1'b1; o.word = ZERO_POS; o.unf = 1'b1;
      end else begin
        o.y = yi;
      end
    end else if (xi[SPEC_B]) begin
      o.early = 1'b1; o.word = {1'b1, 1'b0, xi[SIGN_B], {(EXPW+WIDTH){1'b0}}};
    end else if (xi[ZERO_B]) begin
      o.early = 1'b1; o.word = ONE;
    end else if (int'($signed(xi[WIDTH+:EXPW])) > 21) begin
      o.early = 1'b1;
      if (xi[SIGN_B]) begin o.word = ZERO_POS; o.unf = 1'b1; end
      else begin o.word = SPECIAL_POS; o.ovf = 1'b1; end
    end else begin
      s = int'(FG) + int'($signed(xi[WIDTH+:EXPW])) - int'(WIDTH);
      if (s >= 0) mag = XW'(xi[WIDTH-1:0]) << s;
      else if (-s < int'(WIDTH)) mag = XW'(xi[WIDTH-1:0]) >> (-s);
      else mag = '0;
      o.y = xi[SIGN_B] ? -$signed(mag) : $signed(mag);
    end
    if (o.early) return o;
    // exp_fx: k = round(y / ln2) from the product y * (1/ln2) at scale 2^(2 FG).
    p_round = (XW + CONSTW + 1)'(pk) + ((XW + CONSTW + 1)'(1) <<< (2 * FG - 1));
    o.k = 24'(p_round >>> (2 * FG));
    // r = y - k * ln2, from the product k * ln2.
    o.r = XW'((XW + CONSTW)'(o.y) - pl);
    // Horner over 1/j!, j = TERMS-2 .. 0, each step from its recorded product.
    a = XW'($signed(invfact[TERMS-1]));
    for (int n = 0; n < int'(STEPS); n++) begin
      o.acc[n] = a;
      a = XW'($signed(ph[n]) >>> FG) + XW'($signed(invfact[TERMS-2-n]));
    end
    // _round_norm.
    one_fg = (XW + 1)'(1) <<< FG;
    if ($signed({a[XW-1], a}) >= one_fg) begin
      t = (WIDTH + 2)'(a >>> (FG - WIDTH));
      e = 25'(o.k) + 25'sd1;
    end else begin
      t = (WIDTH + 2)'(a >>> (FG - WIDTH - 1));
      e = 25'(o.k);
    end
    mant = (WIDTH + 1)'((t + (WIDTH + 2)'(1)) >> 1);
    if (mant[WIDTH]) begin
      mant = mant >> 1;
      e = e + 25'sd1;
    end
    // The RTL keeps the exponent in 24 bits.
    e = 25'($signed(e[23:0]));
    if (e > 25'(EMAX)) begin
      o.word = SPECIAL_POS; o.ovf = 1'b1;
    end else if (e < 25'(EMIN)) begin
      o.word = ZERO_POS; o.unf = 1'b1;
    end else begin
      o.word = {3'b000, e[EXPW-1:0], mant[WIDTH-1:0]};
    end
    return o;
  endfunction

  ref_t expected;
  assign expected = reference(fx_q, x_q, yfx_in_q, mulk_p, kln2_p, horner_p);

  // ---- properties ----------------------------------------------------------------
  ap_exp_enum_in_sync: assert property (@(posedge clk)
      enum_codes == {IDLE, MULK, REDK, HORNER, NORM, EMIT});
  ap_exp_one_result: assert property (@(posedge clk) disable iff (!rst_n)
      !out_valid || busy);
  ap_exp_result: assert property (@(posedge clk) disable iff (!rst_n)
      !out_valid || (result == expected.word && ovf == expected.ovf && unf == expected.unf));
  ap_exp_horner_steps: assert property (@(posedge clk) disable iff (!rst_n)
      !out_valid || steps == (expected.early ? 8'd0 : 8'(STEPS)));
  ap_exp_mulk_operand: assert property (@(posedge clk) disable iff (!rst_n)
      !out_valid || expected.early || mulk_y == expected.y);
  ap_exp_kln2_operand: assert property (@(posedge clk) disable iff (!rst_n)
      !out_valid || expected.early || kln2_k == expected.k);
  ap_exp_horner_operands: assert property (@(posedge clk) disable iff (!rst_n)
      !out_valid || expected.early ||
      (horner_acc == expected.acc && horner_r == expected.r && &horner_r_same));

  cp_exp_computed: cover property (@(posedge clk) disable iff (!rst_n)
      out_valid && !expected.early && !ovf && !unf);
  cp_exp_early: cover property (@(posedge clk) disable iff (!rst_n)
      out_valid && expected.early);
  cp_exp_fx_mode: cover property (@(posedge clk) disable iff (!rst_n)
      out_valid && fx_q && !expected.early);
endmodule

// Top: free inputs, the Z64 (or W128) configuration of exp_mpf.
module exp_mpf_check_top #(
    parameter int unsigned W = `ZETA_EXP_W,
    localparam int unsigned LIMBS = W / 64,
    localparam int unsigned FG = W == 64 ? 88 : 152,
    localparam int unsigned CONSTW = W == 64 ? 96 : 160,
    localparam int unsigned TERMS = W == 64 ? 22 : 32,
    localparam int unsigned EXPW = 20,
    localparam int unsigned MPW = W + EXPW + 3,
    localparam int unsigned XW = FG + 32
) (
    input logic clk,
    input logic rst_n,
    input logic in_valid,
    input logic [MPW-1:0] x,
    input logic fx_mode,
    input logic signed [XW-1:0] yfx_in
);
  logic in_ready, out_valid, ovf, unf;
  logic [MPW-1:0] result;
  exp_mpf #(
      .LIMBS(LIMBS), .EXPW(EXPW), .FG(FG), .CONSTW(CONSTW), .TERMS(TERMS),
      .CONSTS_ROM(W == 64 ? "rtl/common/fn/tables/expln_w64_exp.mem"
                          : "rtl/common/fn/tables/expln_w128_exp.mem")
  ) dut (
      .clk, .rst_n, .in_valid, .in_ready, .x, .fx_mode, .yfx_in,
      .out_valid, .result, .ovf, .unf
  );
endmodule

bind exp_mpf exp_mpf_checker #(
    .WIDTH(WIDTH), .EXPW(EXPW), .FG(FG), .CONSTW(CONSTW), .TERMS(TERMS),
    .CONSTS_ROM(CONSTS_ROM)
) u_exp_checker (
    .clk(clk), .rst_n(rst_n),
    .enum_codes({IDLE, MULK, REDK, HORNER, NORM, EMIT}), .state(state),
    .in_valid(in_valid), .in_ready(in_ready), .fx_mode(fx_mode), .x(x), .yfx_in(yfx_in),
    .yfx(yfx), .kreg(kreg), .acc(acc), .r(r),
    .p_mulk(p_mulk), .p_kln2(p_kln2), .p_horner(p_horner),
    .out_valid(out_valid), .result(result), .ovf(ovf), .unf(unf)
);
