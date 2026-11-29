// Sign of Hardy's Z(t) at two Gram points, on the RTL Z(t) path.
//
// The harness drives rs_z_unit (theta, N, the Riemann-Siegel correction and
// the final assembly) together with rs_power_sum (the main sum), as the
// engine does for COMPUTE_Z, for two heights T0 < T1 given in Q32.32. In the
// demo these are consecutive Gram points g_n and g_n+1. It runs the first
// height, then the second, then stops.
//
//   ap_gram_sign_change   Z(T0) and Z(T1) are finite, nonzero and of
//                         opposite sign. On the true Z this proves a zero of
//                         zeta on the critical line between T0 and T1
//                         (formal/em_compositional/lean_hardy/HardyZ.lean).
//   ap_gram_matches_golden  each result equals the bit-true model
//                         (host/zetafpga/golden/rs_z.py and rs_pipe.py),
//                         when ZETA_GRAM_EXPECT gives the two words.
//   ap_gram_rom_covers    the RS table holds the N terms the unit asks for.
//
// The RS table row k-1 holds {ln k / 2pi as Q8.BW, k^(-1/2)} for k = 1..ROWS,
// from host/zetafpga/kernel/rs_setup.py::rs_entry; gen_jobs.py writes it.
`ifndef ZETA_GRAM_T0
  `define ZETA_GRAM_T0 64'h0000_0017_2B97_A5A9  // g_1 = 23.1702827..., Q32.32
`endif
`ifndef ZETA_GRAM_T1
  `define ZETA_GRAM_T1 64'h0000_001B_AB91_0FD4  // g_2 = 27.6701822..., Q32.32
`endif
`ifndef ZETA_GRAM_ROWS
  `define ZETA_GRAM_ROWS 2
`endif
`ifdef ZETA_GRAM_EXPECT
  `define ZETA_GRAM_HAS_EXPECT 1
`else
  `define ZETA_GRAM_HAS_EXPECT 0
  `define ZETA_GRAM_EXPECT '0
`endif
`define ZETA_GRAM_ROM_FILE `"sim_build/zeta_compositional/rom/rs_entries_`ZETA_GRAM_ROWS.mem`"

module zeta_z_gram #(
    parameter logic [63:0] T0 = `ZETA_GRAM_T0,
    parameter logic [63:0] T1 = `ZETA_GRAM_T1,
    parameter int ROWS = `ZETA_GRAM_ROWS,
    parameter bit HAS_EXPECT = `ZETA_GRAM_HAS_EXPECT,
    // Z(T1) in the upper 87 bits, Z(T0) in the lower.
    parameter logic [2*87-1:0] EXPECT = `ZETA_GRAM_EXPECT
) (
    input logic clk,
    input logic rst_n
);
  localparam int WIDTH = 64;
  localparam int EXPW = 20;
  localparam int MPW = WIDTH + EXPW + 3;
  localparam int PHW = WIDTH + 32;
  localparam int BW = PHW + 32;
  localparam int SIGN_BIT = WIDTH + EXPW;
  localparam int ZERO_BIT = WIDTH + EXPW + 1;
  localparam int SPECIAL_BIT = WIDTH + EXPW + 2;
  localparam string TABLES = "rtl/common/fn/tables/";

  // ---- RS table ------------------------------------------------------------
  logic [BW+8+MPW-1:0] rs_table [0:ROWS-1];
  initial $readmemh(`ZETA_GRAM_ROM_FILE, rs_table);

  // ---- driver state ------------------------------------------------------------
  typedef enum logic [2:0] { D_REQ, D_PREP, D_START, D_SUM, D_GIVE, D_RESULT, D_DONE } drive_e;
  drive_e state;
  logic index;  // 0: T0, 1: T1
  logic [23:0] n_q, entry_count;
  logic [MPW-1:0] z_q [0:1];
  logic done;

  // ---- units ---------------------------------------------------------------
  logic z_in_valid, z_in_ready, prep_valid, sum_valid, z_out_valid;
  logic [63:0] t_fx;
  logic [23:0] n_out;
  logic [MPW-1:0] z_o;
  logic ps_start_valid, ps_start_ready, entry_valid, entry_ready, ps_out_valid;
  logic [MPW-1:0] ps_re, ps_im, s_re_q, s_im_q;
  logic [BW+8+MPW-1:0] entry_word;

  rs_z_unit #(
      .LIMBS(1), .PHW(PHW), .FG(88), .CONSTW(96), .CTERMS(11), .EXP_TERMS(22),
      .CEXP_ROM({TABLES, "cexp_w64.mem"}), .EXP_ROM({TABLES, "expln_w64_exp.mem"}),
      .KTERMS(12), .LOG_TERMS(32),
      .THETA_FX_ROM({TABLES, "theta_w64_fx.mem"}), .THETA_MPF_ROM({TABLES, "theta_w64_mpf.mem"}),
      .EXP_ROM2({TABLES, "expln_w128_exp.mem"}), .LN_ROM2({TABLES, "expln_w128_ln.mem"}),
      .NC(37), .KMAX(4), .RSCK_ROM({TABLES, "rsck_w64.mem"})
  ) z_unit (
      .clk, .rst_n,
      .in_valid(z_in_valid), .in_ready(z_in_ready), .t_fx,
      .prep_valid, .n_out,
      .sum_valid, .s_re(s_re_q), .s_im(s_im_q),
      .out_valid(z_out_valid), .z_o
  );

  rs_power_sum #(
      .LIMBS(1), .PHW(PHW), .FG(88), .CONSTW(96), .CTERMS(11), .EXP_TERMS(22),
      .CEXP_ROM({TABLES, "cexp_w64.mem"}), .EXP_ROM({TABLES, "expln_w64_exp.mem"})
  ) power_sum (
      .clk, .rst_n,
      .start_valid(ps_start_valid), .start_ready(ps_start_ready), .t_fx, .n_in(n_q),
      .entry_valid, .entry_ready,
      .lnn2pi(entry_word[MPW+:BW+8]), .amp(entry_word[MPW-1:0]),
      .out_valid(ps_out_valid), .s_re(ps_re), .s_im(ps_im),
      .acc_re_o(), .acc_im_o()
  );

  // ---- driver ----------------------------------------------------------------
  // One height at a time: request, wait for N, run the main sum over the
  // table, hand the sum back, wait for Z.

  assign t_fx = index ? T1 : T0;
  assign z_in_valid = state == D_REQ;
  assign ps_start_valid = state == D_START;
  assign entry_valid = state == D_SUM && entry_count < n_q;
  assign entry_word = rs_table[entry_count < 24'(ROWS) ? entry_count : 24'(ROWS - 1)];
  assign sum_valid = state == D_GIVE;
  assign done = state == D_DONE;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state       <= D_REQ;
      index       <= 1'b0;
      n_q         <= '0;
      entry_count <= '0;
      s_re_q      <= '0;
      s_im_q      <= '0;
    end else begin
      unique case (state)
        D_REQ:    if (z_in_ready) state <= D_PREP;
        D_PREP:   if (prep_valid) begin n_q <= n_out; state <= D_START; end
        D_START:  if (ps_start_ready) begin entry_count <= '0; state <= D_SUM; end
        D_SUM: begin
          if (entry_valid && entry_ready) entry_count <= entry_count + 24'd1;
          if (ps_out_valid) begin s_re_q <= ps_re; s_im_q <= ps_im; state <= D_GIVE; end
        end
        D_GIVE:   state <= D_RESULT;
        D_RESULT: if (z_out_valid) begin
          z_q[index] <= z_o;
          if (index) state <= D_DONE;
          else begin index <= 1'b1; state <= D_REQ; end
        end
        D_DONE:   state <= D_DONE;
        default:  state <= D_REQ;
      endcase
    end
  end

  // ---- properties ------------------------------------------------------------
  function automatic logic signed_value(input logic [MPW-1:0] word);
    return !word[SPECIAL_BIT] && !word[ZERO_BIT] && word[WIDTH-1:0] != '0;
  endfunction

  logic done_q;
  always_ff @(posedge clk) done_q <= rst_n && done;

  // Checked one cycle after the second result is stored.
  ap_gram_sign_change: assert property (@(posedge clk) disable iff (!rst_n)
      done_q |-> signed_value(z_q[0]) && signed_value(z_q[1]) &&
                 z_q[0][SIGN_BIT] != z_q[1][SIGN_BIT]);
  ap_gram_rom_covers: assert property (@(posedge clk) disable iff (!rst_n)
      prep_valid |-> n_out >= 24'd1 && n_out <= 24'(ROWS));
  ap_gram_result_expected: assert property (@(posedge clk) disable iff (!rst_n)
      z_out_valid |-> state == D_RESULT);
  if (HAS_EXPECT) begin : golden
    ap_gram_matches_golden: assert property (@(posedge clk) disable iff (!rst_n)
        z_out_valid && state == D_RESULT |-> z_o == EXPECT[MPW*index +: MPW]);
  end
  cp_gram_first: cover property (@(posedge clk) disable iff (!rst_n)
      z_out_valid && !index);
  cp_gram_done: cover property (@(posedge clk) disable iff (!rst_n) done_q);
endmodule
