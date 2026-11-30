// Dataflow of euler_maclaurin_top against host/zetafpga/golden/zeta_em.py,
// with the three datapath units black-boxed.
//
// npow_s_kernel, mpf_mul and mpf_add are black boxes: their results and
// flags are free values, under the same completion contract as the ctrl job
// (a unit completes only while it holds an operand). The checker steps
// through zeta_em.py's sequence of unit calls on its own, independent of the
// RTL's state encoding:
//
//   at every launch     the RTL starts the unit the model calls next, with
//                       the model's operands (ap_df_launch_kind,
//                       ap_df_npow_operands, ap_df_mul_operands,
//                       ap_df_add_operands, ap_df_bern_beat);
//   at every completion the checker takes the unit's result as the model's
//                       value and moves on;
//   at the output       z_re, z_im, ovf and unf are the model's
//                       (ap_df_result).
//
// Because every unit result is free, this holds for any units. Together
// with the unit jobs (each unit equals its own model, multipliers proved
// separately) it says that euler_maclaurin_top computes exactly zeta_em.py,
// for every request: every sigma, t, N and M, and every stream timing.
// The host contract (which ln(n) rows and Bernoulli coefficients arrive) is
// outside the design; the checker ties each npow call to the entry beat it
// consumed and each tail term to its Bernoulli beat.
//
// Properties are Boolean and the checker reaches the RTL only through bind
// ports, so the yosys-slang flow in ../oss reads this file unchanged.
`ifndef ZETA_DF_N_BOUND
  `define ZETA_DF_N_BOUND 0
`endif
`ifndef ZETA_DF_M_BOUND
  `define ZETA_DF_M_BOUND 0
`endif

module em_dataflow_checker #(
    parameter int unsigned WIDTH = 64,
    parameter int unsigned EXPW = 20,
    parameter int unsigned N_BOUND = 0,  // 0: unbounded
    parameter int unsigned M_BOUND = 0,
    // euler_maclaurin_top's encoding of DONE, its last state, passed from the
    // RTL scope so that a reordered state list stops the elaboration.
    parameter int unsigned RTL_DONE = 53,
    localparam int unsigned MPW = WIDTH + EXPW + 3,
    localparam int unsigned LNW = 96,
    localparam int unsigned BW8 = 136
) (
    input logic clk,
    input logic rst_n,
    // request
    input logic start_valid,
    input logic start_ready,
    input logic ps_only,
    input logic [MPW-1:0] sigma,
    input logic [MPW-1:0] t_mpf,
    input logic [63:0] t_fx,
    input logic [23:0] n_in,
    input logic [11:0] m_in,
    input logic [MPW-1:0] inv_sm1_re,
    input logic [MPW-1:0] inv_sm1_im,
    input logic [MPW-1:0] inv_np2,
    // streams
    input logic entry_valid,
    input logic entry_ready,
    input logic [LNW-1:0] entry_lnn_fx,
    input logic [BW8-1:0] entry_lnn2pi,
    input logic bern_valid,
    input logic bern_ready,
    input logic [MPW-1:0] bern_data,
    // unit launches and results
    input logic np_go,
    input logic [MPW-1:0] np_sigma,
    input logic [LNW-1:0] lnn_q,
    input logic [BW8-1:0] lnn2pi_q,
    input logic [63:0] t_fx_q,
    input logic np_done,
    input logic [MPW-1:0] np_re,
    input logic [MPW-1:0] np_im,
    input logic np_ovf,
    input logic np_unf,
    input logic mul_go,
    input logic [MPW-1:0] mul_x,
    input logic [MPW-1:0] mul_y,
    input logic mul_done,
    input logic [MPW-1:0] mul_out,
    input logic mul_ovf,
    input logic mul_unf,
    input logic add_go,
    input logic [MPW-1:0] add_x,
    input logic [MPW-1:0] add_y,
    input logic add_done,
    input logic [MPW-1:0] add_out,
    input logic add_ovf,
    input logic add_unf,
    // result
    input logic out_valid,
    input logic [MPW-1:0] z_re,
    input logic [MPW-1:0] z_im,
    input logic ovf,
    input logic unf,
    // controller registers, for the lockstep invariants only
    input logic [5:0] state,
    input logic [5:0] ret_cm,
    input logic [5:0] ret_ad,
    input logic rtl_ps_q,
    input logic [23:0] rtl_n_q,
    input logic [23:0] rtl_n_ctr,
    input logic [11:0] rtl_m_q,
    input logic [11:0] rtl_j_ctr,
    input logic [MPW-1:0] rtl_sigma_q,
    input logic [MPW-1:0] rtl_t_mpf_q,
    input logic [MPW-1:0] rtl_inv_re_q,
    input logic [MPW-1:0] rtl_inv_im_q,
    input logic [MPW-1:0] rtl_invnp2_q,
    input logic [MPW-1:0] rtl_sigma1_q,
    input logic [MPW-1:0] rtl_c2r_q,
    input logic [MPW-1:0] rtl_acc_r,
    input logic [MPW-1:0] rtl_acc_i,
    input logic [MPW-1:0] rtl_p_r,
    input logic [MPW-1:0] rtl_p_i,
    input logic [MPW-1:0] rtl_u_r,
    input logic [MPW-1:0] rtl_u_i,
    input logic [MPW-1:0] rtl_x_r,
    input logic [MPW-1:0] rtl_x_i,
    input logic [MPW-1:0] rtl_bern_q,
    input logic [MPW-1:0] rtl_cma_r,
    input logic [MPW-1:0] rtl_cma_i,
    input logic [MPW-1:0] rtl_cmb_r,
    input logic [MPW-1:0] rtl_cmb_i,
    input logic [MPW-1:0] rtl_cmr_r,
    input logic [MPW-1:0] rtl_cmr_i,
    input logic [MPW-1:0] rtl_t1,
    input logic [MPW-1:0] rtl_t2,
    input logic [MPW-1:0] rtl_t3,
    input logic [MPW-1:0] rtl_t4,
    input logic rtl_ovf_r,
    input logic rtl_unf_r
);
  localparam int unsigned SIGN_B = WIDTH + EXPW;
  localparam int unsigned ZERO_B = WIDTH + EXPW + 1;
  localparam int unsigned SPEC_B = WIDTH + EXPW + 2;
  localparam int EMIN = -(1 << (EXPW - 1));
  localparam logic [MPW-1:0] ZERO = {3'b010, {(EXPW+WIDTH){1'b0}}};
  localparam logic [MPW-1:0] ONE = {3'b000, EXPW'(1), 1'b1, {(WIDTH-1){1'b0}}};

  // ---- zeta_em.py helpers ----------------------------------------------------------
  // _int2mpf: exact conversion of a small positive integer.
  function automatic logic [MPW-1:0] int2mpf(input logic [23:0] v);
    int e;
    e = 0;
    for (int i = 0; i < 24; i++) if (v[i]) e = i + 1;
    return {3'b000, EXPW'(e), WIDTH'(v) << (WIDTH - e)};
  endfunction

  // _scale_half: v / 2 by exponent decrement, saturating to signed zero.
  function automatic logic [MPW:0] scale_half(input logic [MPW-1:0] v);  // {unf, word}
    if (v[ZERO_B] || v[SPEC_B]) return {1'b0, v};
    if (int'($signed(v[WIDTH+:EXPW])) - 1 < EMIN)
      return {1'b1, 2'b01, v[SIGN_B], {(EXPW+WIDTH){1'b0}}};
    return {1'b0, v[MPW-1:SIGN_B], EXPW'($signed(v[WIDTH+:EXPW]) - 1), v[WIDTH-1:0]};
  endfunction

  // npow.neg: flip the sign.
  function automatic logic [MPW-1:0] neg(input logic [MPW-1:0] v);
    return v ^ (MPW'(1) << SIGN_B);
  endfunction

  // ---- the request -------------------------------------------------------------------
  logic accepted;
  assign accepted = start_valid && start_ready;

  logic ps_q;
  logic [MPW-1:0] sigma_q, t_mpf_q, inv_re_q, inv_im_q, inv_np2_q;
  logic [63:0] t_fx_req;
  logic [23:0] n_q;
  logic [11:0] m_q;

  // ---- the model's steps -------------------------------------------------------------
  typedef enum logic [4:0] {
    R_IDLE,
    R_PS_NPOW, R_PS_ADD_R, R_PS_ADD_I,       // acc += n^-s,              n = 1..N
    R_P_NPOW,                                // p = (N+1)^-s
    R_I_MUL_R, R_I_MUL_I,                    // a = p * (N+1)
    R_CM1, R_CM2, R_CM3, R_CM4, R_CA1, R_CA2,  // _cmul
    R_I_ADD_R, R_I_ADD_I,                    // acc += a * 1/(s-1)
    R_H_ADD_R, R_H_ADD_I,                    // acc += p / 2
    R_T_ADD,                                 // sigma1 = sigma + 1
    R_T_NPOW,                                // q = (N+1)^-(s+1)
    R_TB_MUL_R, R_TB_MUL_I,                  // x = u * B_2j/(2j)!
    R_TB_ADD_R, R_TB_ADD_I,                  // acc += x
    R_TB_C1, R_TB_C2,                        // sigma + 2j-1, sigma + 2j
    R_TB_S_R, R_TB_S_I,                      // u = u * 1/(N+1)^2
    R_DONE
  } rstep_e;
  typedef enum logic [1:0] { CM_INT, CM_T, CM_U1, CM_U2 } cmctx_e;
  typedef enum logic [1:0] { U_NONE, U_NPOW, U_MUL, U_ADD } unit_e;

  rstep_e pc;
  cmctx_e cm_ctx;
  logic [23:0] n_ctr;
  logic [11:0] j_ctr;
  logic [MPW-1:0] acc_r, acc_i, x_r, x_i, p_r, p_i, a_r, a_i, u_r, u_i, sigma1;
  logic [MPW-1:0] cm_ar, cm_ai, cm_br, cm_bi, t1, t2, t3, t4, c_r, c_i, cr1, cr2;
  logic flag_o, flag_u;
  logic [24:0] entry_beats;
  logic [12:0] bern_beats;
  logic [LNW-1:0] last_lnn;
  logic [BW8-1:0] last_lnn2pi;
  logic [MPW-1:0] last_bern;
  logic [MPW:0] half_r, half_i;
  assign half_r = scale_half(p_r);
  assign half_i = scale_half(p_i);

  // The call the model makes next, from the checker's own state.
  unit_e exp_unit;
  logic [MPW-1:0] exp_x, exp_y, exp_np_sigma;
  logic [24:0] exp_beat;
  always_comb begin
    exp_unit = U_NONE;
    exp_x = '0;
    exp_y = '0;
    exp_np_sigma = '0;
    exp_beat = '0;
    unique case (pc)
      R_PS_NPOW:  begin exp_unit = U_NPOW; exp_np_sigma = sigma_q; exp_beat = 25'(n_ctr); end
      R_PS_ADD_R: begin exp_unit = U_ADD; exp_x = acc_r; exp_y = x_r; end
      R_PS_ADD_I: begin exp_unit = U_ADD; exp_x = acc_i; exp_y = x_i; end
      R_P_NPOW:   begin exp_unit = U_NPOW; exp_np_sigma = sigma_q; exp_beat = 25'(n_q) + 25'd1; end
      R_I_MUL_R:  begin exp_unit = U_MUL; exp_x = p_r; exp_y = int2mpf(n_q + 24'd1); end
      R_I_MUL_I:  begin exp_unit = U_MUL; exp_x = p_i; exp_y = int2mpf(n_q + 24'd1); end
      R_CM1:      begin exp_unit = U_MUL; exp_x = cm_ar; exp_y = cm_br; end
      R_CM2:      begin exp_unit = U_MUL; exp_x = cm_ai; exp_y = cm_bi; end
      R_CM3:      begin exp_unit = U_MUL; exp_x = cm_ar; exp_y = cm_bi; end
      R_CM4:      begin exp_unit = U_MUL; exp_x = cm_ai; exp_y = cm_br; end
      R_CA1:      begin exp_unit = U_ADD; exp_x = t1; exp_y = neg(t2); end
      R_CA2:      begin exp_unit = U_ADD; exp_x = t3; exp_y = t4; end
      R_I_ADD_R:  begin exp_unit = U_ADD; exp_x = acc_r; exp_y = c_r; end
      R_I_ADD_I:  begin exp_unit = U_ADD; exp_x = acc_i; exp_y = c_i; end
      R_H_ADD_R:  begin exp_unit = U_ADD; exp_x = acc_r; exp_y = half_r[MPW-1:0]; end
      R_H_ADD_I:  begin exp_unit = U_ADD; exp_x = acc_i; exp_y = half_i[MPW-1:0]; end
      R_T_ADD:    begin exp_unit = U_ADD; exp_x = sigma_q; exp_y = ONE; end
      R_T_NPOW:   begin exp_unit = U_NPOW; exp_np_sigma = sigma1; exp_beat = 25'(n_q) + 25'd2; end
      R_TB_MUL_R: begin exp_unit = U_MUL; exp_x = u_r; exp_y = last_bern; end
      R_TB_MUL_I: begin exp_unit = U_MUL; exp_x = u_i; exp_y = last_bern; end
      R_TB_ADD_R: begin exp_unit = U_ADD; exp_x = acc_r; exp_y = x_r; end
      R_TB_ADD_I: begin exp_unit = U_ADD; exp_x = acc_i; exp_y = x_i; end
      R_TB_C1:    begin exp_unit = U_ADD; exp_x = sigma_q; exp_y = int2mpf(24'(2 * j_ctr) - 24'd1); end
      R_TB_C2:    begin exp_unit = U_ADD; exp_x = sigma_q; exp_y = int2mpf(24'(2 * j_ctr)); end
      R_TB_S_R:   begin exp_unit = U_MUL; exp_x = u_r; exp_y = inv_np2_q; end
      R_TB_S_I:   begin exp_unit = U_MUL; exp_x = u_i; exp_y = inv_np2_q; end
      default: ;
    endcase
  end

  // The completion of the call in progress, and the model's result.
  logic done_now;
  logic [MPW-1:0] res_a, res_b;
  always_comb begin
    done_now = exp_unit == U_NPOW ? np_done : exp_unit == U_MUL ? mul_done :
               exp_unit == U_ADD ? add_done : 1'b0;
    res_a = exp_unit == U_NPOW ? np_re : exp_unit == U_MUL ? mul_out : add_out;
    res_b = np_im;
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      pc          <= R_IDLE;
      entry_beats <= '0;
      bern_beats  <= '0;
    end else begin
      if (entry_valid && entry_ready) begin
        entry_beats <= entry_beats + 25'd1;
        last_lnn    <= entry_lnn_fx;
        last_lnn2pi <= entry_lnn2pi;
      end
      if (bern_valid && bern_ready) begin
        bern_beats <= bern_beats + 13'd1;
        last_bern  <= bern_data;
      end
      // Flags: every unit completion, as the RTL and the model collect them,
      // and the underflow of _scale_half when the half term is formed.
      flag_o <= flag_o | (np_done & np_ovf) | (mul_done & mul_ovf) | (add_done & add_ovf);
      flag_u <= flag_u | (np_done & np_unf) | (mul_done & mul_unf) | (add_done & add_unf) |
                (done_now && pc == R_I_ADD_I && (half_r[MPW] || half_i[MPW]));
      if (accepted) begin
        ps_q      <= ps_only;
        sigma_q   <= sigma;
        t_mpf_q   <= t_mpf;
        t_fx_req  <= t_fx;
        n_q       <= n_in;
        m_q       <= m_in;
        inv_re_q  <= inv_sm1_re;
        inv_im_q  <= inv_sm1_im;
        inv_np2_q <= inv_np2;
        acc_r     <= ZERO;
        acc_i     <= ZERO;
        flag_o    <= 1'b0;
        flag_u    <= 1'b0;
        n_ctr     <= 24'd1;
        entry_beats <= '0;
        bern_beats  <= '0;
        pc        <= R_PS_NPOW;
      end else if (out_valid) begin
        pc <= R_IDLE;
      end else if (done_now) begin
        unique case (pc)
          R_PS_NPOW:  begin x_r <= np_re; x_i <= np_im; pc <= R_PS_ADD_R; end
          R_PS_ADD_R: begin acc_r <= res_a; pc <= R_PS_ADD_I; end
          R_PS_ADD_I: begin
            acc_i <= res_a;
            if (n_ctr == n_q) pc <= ps_q ? R_DONE : R_P_NPOW;
            else begin n_ctr <= n_ctr + 24'd1; pc <= R_PS_NPOW; end
          end
          R_P_NPOW:   begin p_r <= np_re; p_i <= np_im; pc <= R_I_MUL_R; end
          R_I_MUL_R:  begin a_r <= res_a; pc <= R_I_MUL_I; end
          R_I_MUL_I:  begin
            a_i <= res_a;
            cm_ar <= a_r; cm_ai <= res_a; cm_br <= inv_re_q; cm_bi <= inv_im_q;
            cm_ctx <= CM_INT; pc <= R_CM1;
          end
          R_CM1: begin t1 <= res_a; pc <= R_CM2; end
          R_CM2: begin t2 <= res_a; pc <= R_CM3; end
          R_CM3: begin t3 <= res_a; pc <= R_CM4; end
          R_CM4: begin t4 <= res_a; pc <= R_CA1; end
          R_CA1: begin c_r <= res_a; pc <= R_CA2; end
          R_CA2: begin
            unique case (cm_ctx)
              CM_INT: begin c_i <= res_a; pc <= R_I_ADD_R; end
              CM_T:   begin u_r <= c_r; u_i <= res_a; j_ctr <= 12'd1; pc <= R_TB_MUL_R; end
              CM_U1:  begin
                u_r <= c_r; u_i <= res_a;
                cm_ar <= c_r; cm_ai <= res_a; cm_br <= cr2; cm_bi <= t_mpf_q;
                cm_ctx <= CM_U2; pc <= R_CM1;
              end
              default: begin u_r <= c_r; u_i <= res_a; pc <= R_TB_S_R; end  // CM_U2
            endcase
          end
          R_I_ADD_R: begin acc_r <= res_a; pc <= R_I_ADD_I; end
          R_I_ADD_I: begin
            acc_i <= res_a;
            pc <= R_H_ADD_R;
          end
          R_H_ADD_R: begin acc_r <= res_a; pc <= R_H_ADD_I; end
          R_H_ADD_I: begin acc_i <= res_a; pc <= R_T_ADD; end
          R_T_ADD:   begin sigma1 <= res_a; pc <= R_T_NPOW; end
          R_T_NPOW:  begin
            cm_ar <= sigma_q; cm_ai <= t_mpf_q; cm_br <= np_re; cm_bi <= np_im;
            cm_ctx <= CM_T; pc <= R_CM1;
          end
          R_TB_MUL_R: begin x_r <= res_a; pc <= R_TB_MUL_I; end
          R_TB_MUL_I: begin x_i <= res_a; pc <= R_TB_ADD_R; end
          R_TB_ADD_R: begin acc_r <= res_a; pc <= R_TB_ADD_I; end
          R_TB_ADD_I: begin
            acc_i <= res_a;
            pc <= j_ctr == m_q ? R_DONE : R_TB_C1;
          end
          R_TB_C1: begin cr1 <= res_a; pc <= R_TB_C2; end
          R_TB_C2: begin
            cr2 <= res_a;
            cm_ar <= u_r; cm_ai <= u_i; cm_br <= cr1; cm_bi <= t_mpf_q;
            cm_ctx <= CM_U1; pc <= R_CM1;
          end
          R_TB_S_R: begin u_r <= res_a; pc <= R_TB_S_I; end
          R_TB_S_I: begin u_i <= res_a; j_ctr <= j_ctr + 12'd1; pc <= R_TB_MUL_R; end
          default: ;
        endcase
      end
    end
  end

  // ---- environment: legal requests and the unit completion contract ----------------------
  // zeta_em.py requires 0 < N + 1 < 2^24 (_int2mpf). The RTL computes N + 1
  // in 24 bits, so N = 2^24 - 1 would wrap to 0 there; it is outside the model.
  a_df_n_legal: assume property (@(posedge clk) disable iff (!rst_n)
      !accepted || (n_in >= 24'd1 && n_in != 24'hff_ffff &&
                    (N_BOUND == 0 || n_in <= 24'(N_BOUND))));
  a_df_m_legal: assume property (@(posedge clk) disable iff (!rst_n)
      !accepted || ((ps_only || m_in >= 12'd1) && (M_BOUND == 0 || m_in <= 12'(M_BOUND))));

  logic np_busy, mul_busy, add_busy;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      np_busy <= 1'b0; mul_busy <= 1'b0; add_busy <= 1'b0;
    end else begin
      if (np_go) np_busy <= 1'b1; else if (np_done) np_busy <= 1'b0;
      if (mul_go) mul_busy <= 1'b1; else if (mul_done) mul_busy <= 1'b0;
      if (add_go) add_busy <= 1'b1; else if (add_done) add_busy <= 1'b0;
    end
  end
  a_df_np_done: assume property (@(posedge clk) disable iff (!rst_n) !np_done || np_busy);
  a_df_mul_done: assume property (@(posedge clk) disable iff (!rst_n) !mul_done || mul_busy);
  a_df_add_done: assume property (@(posedge clk) disable iff (!rst_n) !add_done || add_busy);

  // ---- properties ------------------------------------------------------------------------
  logic p_launch_kind, p_npow_operands, p_mul_operands, p_add_operands, p_bern_beat, p_result;
  assign p_launch_kind = (!np_go || exp_unit == U_NPOW) && (!mul_go || exp_unit == U_MUL) &&
                         (!add_go || exp_unit == U_ADD);
  assign p_npow_operands = !np_go || (np_sigma == exp_np_sigma && lnn_q == last_lnn &&
                           lnn2pi_q == last_lnn2pi && t_fx_q == t_fx_req &&
                           entry_beats == exp_beat);
  assign p_mul_operands = !mul_go || (mul_x == exp_x && mul_y == exp_y);
  assign p_add_operands = !add_go || (add_x == exp_x && add_y == exp_y);
  assign p_bern_beat = !(mul_go && pc == R_TB_MUL_R) || bern_beats == 13'(j_ctr);
  assign p_result = !out_valid || (pc == R_DONE && z_re == acc_r && z_im == acc_i &&
                                   ovf == flag_o && unf == flag_u);

  ap_df_launch_kind: assert property (@(posedge clk) disable iff (!rst_n) p_launch_kind);
  ap_df_npow_operands: assert property (@(posedge clk) disable iff (!rst_n) p_npow_operands);
  ap_df_mul_operands: assert property (@(posedge clk) disable iff (!rst_n) p_mul_operands);
  ap_df_add_operands: assert property (@(posedge clk) disable iff (!rst_n) p_add_operands);
  ap_df_bern_beat: assert property (@(posedge clk) disable iff (!rst_n) p_bern_beat);
  ap_df_result: assert property (@(posedge clk) disable iff (!rst_n) p_result);

  cp_df_result_full: cover property (@(posedge clk) disable iff (!rst_n)
      out_valid && !ps_q && n_q >= 24'd2 && m_q >= 12'd2);
  cp_df_result_ps_only: cover property (@(posedge clk) disable iff (!rst_n) out_valid && ps_q);

  // ---- lockstep invariants -------------------------------------------------------------
  // The properties above hold at every depth, not only to a bound, if the checker and
  // the controller stay in lockstep: the model step pc is a function of the RTL state,
  // every RTL register the controller will feed to a unit equals the model value the
  // checker holds for it, and the units are busy exactly in the wait states. The
  // h_df_* assertions state this, one aspect each, so that a counterexample to
  // induction names the aspect it breaks. ap_df_lockstep is their conjunction with
  // the six properties: a single assertion that is inductive on its own, so a
  // k-induction engine can close it without helper bookkeeping, and with it every
  // ap_df_* property.
  //
  // Copy of euler_maclaurin_top.state_e (checked against RTL_DONE below).
  localparam logic [5:0]
      S_IDLE = 6'd0,
      S_PS_REQ = 6'd1,
      S_PS_W = 6'd2,
      S_P_REQ = 6'd3,
      S_P_W = 6'd4,
      S_INT_M1 = 6'd5,
      S_INT_M1W = 6'd6,
      S_INT_M2 = 6'd7,
      S_INT_M2W = 6'd8,
      S_INT_CM = 6'd9,
      S_INT_ACC = 6'd10,
      S_HALF = 6'd11,
      S_T_S1 = 6'd12,
      S_T_S1W = 6'd13,
      S_T_REQ = 6'd14,
      S_T_W = 6'd15,
      S_T_CM = 6'd16,
      S_T_U0 = 6'd17,
      S_TB_REQ = 6'd18,
      S_TB_M1 = 6'd19,
      S_TB_M1W = 6'd20,
      S_TB_M2 = 6'd21,
      S_TB_M2W = 6'd22,
      S_TB_ACC = 6'd23,
      S_TB_NEXT = 6'd24,
      S_TB_C1 = 6'd25,
      S_TB_C1W = 6'd26,
      S_TB_C2 = 6'd27,
      S_TB_C2W = 6'd28,
      S_TB_UCM1 = 6'd29,
      S_TB_U1 = 6'd30,
      S_TB_UCM2 = 6'd31,
      S_TB_U2 = 6'd32,
      S_TB_S1 = 6'd33,
      S_TB_S1W = 6'd34,
      S_TB_S2 = 6'd35,
      S_TB_S2W = 6'd36,
      S_CM_P1 = 6'd37,
      S_CM_W1 = 6'd38,
      S_CM_P2 = 6'd39,
      S_CM_W2 = 6'd40,
      S_CM_P3 = 6'd41,
      S_CM_W3 = 6'd42,
      S_CM_P4 = 6'd43,
      S_CM_W4 = 6'd44,
      S_CM_A1 = 6'd45,
      S_CM_WA1 = 6'd46,
      S_CM_A2 = 6'd47,
      S_CM_WA2 = 6'd48,
      S_AD_R = 6'd49,
      S_AD_WR = 6'd50,
      S_AD_I = 6'd51,
      S_AD_WI = 6'd52,
      S_DONE = 6'd53;
  if (RTL_DONE != int'(S_DONE)) begin : state_encoding_mismatch
    $error("em_dataflow_checker: state list differs from euler_maclaurin_top.state_e");
  end

  logic in_cm, in_ad, np_wait, mul_wait, add_wait, ad_ps, ad_int, ad_half, ad_tb, ad_im;
  assign in_cm = state inside {[S_CM_P1:S_CM_WA2]};
  assign in_ad = state inside {[S_AD_R:S_AD_WI]};
  assign np_wait = state inside {S_PS_W, S_P_W, S_T_W};
  assign mul_wait = state inside {S_INT_M1W, S_INT_M2W, S_TB_M1W, S_TB_M2W, S_TB_S1W, S_TB_S2W,
                                   S_CM_W1, S_CM_W2, S_CM_W3, S_CM_W4};
  assign add_wait = state inside {S_T_S1W, S_TB_C1W, S_TB_C2W, S_CM_WA1, S_CM_WA2, S_AD_WR, S_AD_WI};
  assign ad_ps = in_ad && ret_ad inside {S_PS_REQ, S_P_REQ, S_DONE};
  assign ad_int = in_ad && ret_ad == S_HALF;
  assign ad_half = in_ad && ret_ad == S_T_S1;
  assign ad_tb = in_ad && ret_ad == S_TB_NEXT;
  assign ad_im = state inside {S_AD_I, S_AD_WI};

  // The model step that belongs to each controller state.
  rstep_e exp_pc;
  always_comb begin
    unique case (state)
      S_IDLE:                     exp_pc = out_valid ? R_DONE : R_IDLE;
      S_PS_REQ, S_PS_W:           exp_pc = R_PS_NPOW;
      S_P_REQ, S_P_W:             exp_pc = R_P_NPOW;
      S_INT_M1, S_INT_M1W:        exp_pc = R_I_MUL_R;
      S_INT_M2, S_INT_M2W:        exp_pc = R_I_MUL_I;
      S_INT_CM:                   exp_pc = R_CM1;
      S_INT_ACC:                  exp_pc = R_I_ADD_R;
      S_HALF:                     exp_pc = R_H_ADD_R;
      S_T_S1, S_T_S1W:            exp_pc = R_T_ADD;
      S_T_REQ, S_T_W:             exp_pc = R_T_NPOW;
      S_T_U0, S_TB_REQ, S_TB_M1, S_TB_M1W: exp_pc = R_TB_MUL_R;
      S_TB_M2, S_TB_M2W:          exp_pc = R_TB_MUL_I;
      S_TB_NEXT:                  exp_pc = j_ctr == m_q ? R_DONE : R_TB_C1;
      S_TB_C1, S_TB_C1W:          exp_pc = R_TB_C1;
      S_TB_C2, S_TB_C2W:          exp_pc = R_TB_C2;
      S_TB_UCM1, S_TB_U1, S_TB_UCM2: exp_pc = R_CM1;
      S_TB_U2, S_TB_S1, S_TB_S1W: exp_pc = R_TB_S_R;
      S_TB_S2, S_TB_S2W:          exp_pc = R_TB_S_I;
      S_CM_P1, S_CM_W1:           exp_pc = R_CM1;
      S_CM_P2, S_CM_W2:           exp_pc = R_CM2;
      S_CM_P3, S_CM_W3:           exp_pc = R_CM3;
      S_CM_P4, S_CM_W4:           exp_pc = R_CM4;
      S_CM_A1, S_CM_WA1:          exp_pc = R_CA1;
      S_CM_A2, S_CM_WA2:          exp_pc = R_CA2;
      S_AD_R, S_AD_WR, S_AD_I, S_AD_WI:
        exp_pc = ad_ps ? (ad_im ? R_PS_ADD_I : R_PS_ADD_R) :
                 ad_int ? (ad_im ? R_I_ADD_I : R_I_ADD_R) :
                 ad_half ? (ad_im ? R_H_ADD_I : R_H_ADD_R) :
                           (ad_im ? R_TB_ADD_I : R_TB_ADD_R);
      S_DONE:                     exp_pc = R_DONE;
      default:                    exp_pc = R_IDLE;
    endcase
  end

  // Phases of the model, from the checker's own state.
  logic active, pc_cm, ph_ps, ph_int, ph_tail, cm_t, u_ready, beats_taken;
  assign active = pc != R_IDLE;
  assign pc_cm = pc inside {[R_CM1:R_CA2]};
  assign ph_ps = pc inside {R_PS_NPOW, R_PS_ADD_R, R_PS_ADD_I};
  assign ph_int = pc inside {R_I_MUL_R, R_I_MUL_I, R_I_ADD_R, R_I_ADD_I, R_H_ADD_R, R_H_ADD_I,
                             R_T_ADD} || (pc_cm && cm_ctx == CM_INT);
  assign cm_t = pc_cm && cm_ctx == CM_T;
  assign ph_tail = pc inside {[R_TB_MUL_R:R_TB_S_I]} || (pc_cm && cm_ctx inside {CM_U1, CM_U2});
  // The RTL has loaded u (and j) from the model's values.
  assign u_ready = ph_tail && !(state inside {S_T_U0, S_TB_U1, S_TB_U2});
  // The Bernoulli beat of the current tail term has arrived.
  assign beats_taken = ph_tail && !(state inside {S_T_U0, S_TB_REQ});

  logic h_state, h_pc, h_units, h_request, h_power_sum, h_entries, h_middle, h_cmul, h_tail;
  logic h_operands;
  // Legal controller encodings; the step follows the controller state.
  assign h_state = state <= S_DONE && state != S_T_CM && state != S_TB_ACC &&
                   (!in_ad || ret_ad inside {S_PS_REQ, S_P_REQ, S_DONE, S_HALF, S_T_S1, S_TB_NEXT}) &&
                   (!in_cm || ret_cm inside {S_INT_ACC, S_T_U0, S_TB_U1, S_TB_U2}) &&
                   (!out_valid || state == S_IDLE);
  assign h_pc = pc == exp_pc;
  // One unit at a time, and only in its wait states: launched in the first cycle,
  // busy until it completes.
  assign h_units = (np_wait ? np_go ^ np_busy : !np_go && !np_busy) &&
                   (mul_wait ? mul_go ^ mul_busy : !mul_go && !mul_busy) &&
                   (add_wait ? add_go ^ add_busy : !add_go && !add_busy);
  // The request, the accumulator and the flags agree for the whole transaction.
  // The half term's underflow enters the model's flag one cycle before the RTL's.
  assign h_request = !active || (
      rtl_ps_q == ps_q && rtl_n_q == n_q && rtl_m_q == m_q && rtl_sigma_q == sigma_q &&
      rtl_t_mpf_q == t_mpf_q && t_fx_q == t_fx_req && rtl_inv_re_q == inv_re_q &&
      rtl_inv_im_q == inv_im_q && rtl_invnp2_q == inv_np2_q &&
      rtl_acc_r == acc_r && rtl_acc_i == acc_i && rtl_ovf_r == flag_o &&
      (state == S_HALF ? flag_u == (rtl_unf_r | half_r[MPW] | half_i[MPW]) : rtl_unf_r == flag_u) &&
      n_q >= 24'd1 && n_q != 24'hff_ffff && (ps_q || m_q >= 12'd1) &&
      (!ps_q || ph_ps || pc == R_DONE));
  // Power sum: the RTL counts n one step ahead while it accumulates.
  assign h_power_sum = !ph_ps || (
      n_ctr >= 24'd1 && n_ctr <= n_q &&
      (pc == R_PS_NPOW ? rtl_n_ctr == n_ctr :
          rtl_n_ctr == n_ctr + 24'd1 && rtl_x_r == x_r && rtl_x_i == x_i &&
          ret_ad == (n_ctr == n_q ? (ps_q ? S_DONE : S_P_REQ) : S_PS_REQ)));
  // ln(n) beats consumed, by phase; the Bernoulli stream is untouched before the tail.
  assign h_entries =
      (!ph_ps || entry_beats == (state == S_PS_REQ ? 25'(n_ctr) - 25'd1 : 25'(n_ctr))) &&
      (pc != R_P_NPOW || entry_beats == (state == S_P_REQ ? 25'(n_q) : 25'(n_q) + 25'd1)) &&
      (!ph_int || entry_beats == 25'(n_q) + 25'd1) &&
      (pc != R_T_NPOW || entry_beats == (state == S_T_REQ ? 25'(n_q) + 25'd1 : 25'(n_q) + 25'd2)) &&
      (!(ph_tail || cm_t) || entry_beats == 25'(n_q) + 25'd2) &&
      (!(ph_ps || pc == R_P_NPOW || ph_int || pc == R_T_NPOW || cm_t) || bern_beats == '0);
  // Integral and half terms: p, the operands of the integral product, and the
  // addend the RTL stages in x.
  assign h_middle =
      (!(ph_int || pc == R_T_NPOW || cm_t || ph_tail) || (rtl_p_r == p_r && rtl_p_i == p_i)) &&
      (pc != R_I_MUL_I || rtl_cma_r == a_r) &&
      (state != S_INT_CM || (rtl_cma_r == cm_ar && rtl_cma_i == cm_ai &&
                             cm_br == inv_re_q && cm_bi == inv_im_q && cm_ctx == CM_INT)) &&
      (state != S_INT_ACC || (rtl_cmr_r == c_r && rtl_cmr_i == c_i)) &&
      (!ad_int || (rtl_x_r == c_r && rtl_x_i == c_i)) &&
      (!ad_half || (rtl_x_r == half_r[MPW-1:0] && rtl_x_i == half_i[MPW-1:0])) &&
      (!(pc == R_T_NPOW || cm_t || ph_tail) || rtl_sigma1_q == sigma1);
  // Complex multiply: context, operands and partial products.
  assign h_cmul =
      (!in_cm || (rtl_cma_r == cm_ar && rtl_cma_i == cm_ai && rtl_cmb_r == cm_br &&
                  rtl_cmb_i == cm_bi &&
                  cm_ctx == (ret_cm == S_INT_ACC ? CM_INT : ret_cm == S_T_U0 ? CM_T :
                             ret_cm == S_TB_U1 ? CM_U1 : CM_U2))) &&
      (!(in_cm && pc inside {[R_CM2:R_CA2]}) || rtl_t1 == t1) &&
      (!(in_cm && pc inside {[R_CM3:R_CA2]}) || rtl_t2 == t2) &&
      (!(in_cm && pc inside {[R_CM4:R_CA2]}) || rtl_t3 == t3) &&
      (!(in_cm && pc inside {R_CA1, R_CA2}) || rtl_t4 == t4) &&
      (!(in_cm && pc == R_CA2) || rtl_cmr_r == c_r) &&
      (!(state inside {S_T_U0, S_TB_U1, S_TB_U2}) || (rtl_cmr_r == u_r && rtl_cmr_i == u_i));
  // Bernoulli tail: u, j, the beat count and coefficient, and the Pochhammer factors.
  assign h_tail =
      (!ph_tail || (j_ctr >= 12'd1 && j_ctr <= m_q)) &&
      // Past the accumulation of term j the loop continues, so j < M.
      (!(pc inside {R_TB_C1, R_TB_C2, R_TB_S_R, R_TB_S_I} ||
         (pc_cm && cm_ctx inside {CM_U1, CM_U2})) || j_ctr < m_q) &&
      (state != S_TB_NEXT || rtl_j_ctr == j_ctr) &&
      (!u_ready || (rtl_u_r == u_r && rtl_u_i == u_i && rtl_j_ctr == j_ctr)) &&
      (!(ph_tail && !beats_taken) || bern_beats == 13'(j_ctr) - 13'd1) &&
      (!beats_taken || bern_beats == 13'(j_ctr)) &&
      (!(beats_taken && pc inside {R_TB_MUL_R, R_TB_MUL_I}) || rtl_bern_q == last_bern) &&
      (pc != R_TB_MUL_I || rtl_x_r == x_r) &&
      (!ad_tb || (rtl_x_r == x_r && rtl_x_i == x_i)) &&
      (pc != R_TB_C2 || rtl_cmb_r == cr1) &&
      (state != S_TB_UCM1 || (rtl_cmb_r == cm_br && rtl_c2r_q == cr2 && cm_ar == u_r &&
                              cm_ai == u_i && cm_bi == t_mpf_q && cm_ctx == CM_U1)) &&
      (!(in_cm && cm_ctx == CM_U1) || rtl_c2r_q == cr2) &&
      (state != S_TB_U1 || (rtl_c2r_q == cm_br && cm_ar == u_r && cm_ai == u_i &&
                            cm_bi == t_mpf_q && cm_ctx == CM_U2)) &&
      (state != S_TB_UCM2 || (rtl_c2r_q == cm_br && cm_ar == u_r && cm_ai == u_i &&
                              cm_bi == t_mpf_q && cm_ctx == CM_U2));
  // While a unit works, the operands it was given are the model's.
  assign h_operands =
      (!np_wait || (np_sigma == exp_np_sigma && lnn_q == last_lnn && lnn2pi_q == last_lnn2pi &&
                    t_fx_q == t_fx_req && entry_beats == exp_beat)) &&
      (!mul_wait || (mul_x == exp_x && mul_y == exp_y)) &&
      (!add_wait || (add_x == exp_x && add_y == exp_y));

  h_df_state: assert property (@(posedge clk) disable iff (!rst_n) h_state);
  h_df_pc: assert property (@(posedge clk) disable iff (!rst_n) h_pc);
  h_df_units: assert property (@(posedge clk) disable iff (!rst_n) h_units);
  h_df_request: assert property (@(posedge clk) disable iff (!rst_n) h_request);
  h_df_power_sum: assert property (@(posedge clk) disable iff (!rst_n) h_power_sum);
  h_df_entries: assert property (@(posedge clk) disable iff (!rst_n) h_entries);
  h_df_middle: assert property (@(posedge clk) disable iff (!rst_n) h_middle);
  h_df_cmul: assert property (@(posedge clk) disable iff (!rst_n) h_cmul);
  h_df_tail: assert property (@(posedge clk) disable iff (!rst_n) h_tail);
  h_df_operands: assert property (@(posedge clk) disable iff (!rst_n) h_operands);
  ap_df_lockstep: assert property (@(posedge clk) disable iff (!rst_n)
      h_state && h_pc && h_units && h_request && h_power_sum && h_entries && h_middle &&
      h_cmul && h_tail && h_operands && p_launch_kind && p_npow_operands && p_mul_operands &&
      p_add_operands && p_bern_beat && p_result);
endmodule

// Top: every input of euler_maclaurin_top free, Z64 configuration.
module em_dataflow_top (
    input logic         clk,
    input logic         rst_n,
    input logic         start_valid,
    input logic         ps_only,
    input logic [86:0]  sigma,
    input logic [86:0]  t_mpf,
    input logic [63:0]  t_fx,
    input logic [23:0]  n_in,
    input logic [11:0]  m_in,
    input logic [86:0]  inv_sm1_re,
    input logic [86:0]  inv_sm1_im,
    input logic [86:0]  inv_np2,
    input logic         entry_valid,
    input logic [95:0]  entry_lnn_fx,
    input logic [135:0] entry_lnn2pi,
    input logic         bern_valid,
    input logic [86:0]  bern_data
);
  logic start_ready, entry_ready, bern_ready, out_valid, ovf, unf;
  logic [86:0] z_re, z_im;

  euler_maclaurin_top #(
      .LIMBS(1), .EXPW(20), .PHW(96), .FG(88), .CONSTW(96),
      .TERMS(22), .CTERMS(11),
      .EXP_ROM("rtl/common/fn/tables/expln_w64_exp.mem"),
      .CEXP_ROM("rtl/common/fn/tables/cexp_w64.mem")
  ) dut (
      .clk, .rst_n, .start_valid, .start_ready, .ps_only,
      .sigma, .t_mpf, .t_fx, .n_in, .m_in,
      .inv_sm1_re, .inv_sm1_im, .inv_np2,
      .entry_valid, .entry_ready, .entry_lnn_fx, .entry_lnn2pi,
      .bern_valid, .bern_ready, .bern_data,
      .out_valid, .z_re, .z_im, .ovf, .unf
  );
endmodule

bind euler_maclaurin_top em_dataflow_checker #(
    .WIDTH(WIDTH), .EXPW(EXPW), .N_BOUND(`ZETA_DF_N_BOUND), .M_BOUND(`ZETA_DF_M_BOUND),
    .RTL_DONE(int'(DONE))
) u_dataflow_checker (
    .clk(clk), .rst_n(rst_n),
    .start_valid(start_valid), .start_ready(start_ready), .ps_only(ps_only),
    .sigma(sigma), .t_mpf(t_mpf), .t_fx(t_fx), .n_in(n_in), .m_in(m_in),
    .inv_sm1_re(inv_sm1_re), .inv_sm1_im(inv_sm1_im), .inv_np2(inv_np2),
    .entry_valid(entry_valid), .entry_ready(entry_ready),
    .entry_lnn_fx(entry_lnn_fx), .entry_lnn2pi(entry_lnn2pi),
    .bern_valid(bern_valid), .bern_ready(bern_ready), .bern_data(bern_data),
    .np_go(np_go), .np_sigma(np_sigma), .lnn_q(lnn_q), .lnn2pi_q(lnn2pi_q), .t_fx_q(t_fx_q),
    .np_done(np_done), .np_re(np_re), .np_im(np_im), .np_ovf(np_ovf), .np_unf(np_unf),
    .mul_go(mul_go), .mul_x(mul_x), .mul_y(mul_y),
    .mul_done(mul_done), .mul_out(mul_out), .mul_ovf(mul_ovf), .mul_unf(mul_unf),
    .add_go(add_go), .add_x(add_x), .add_y(add_y),
    .add_done(add_done), .add_out(add_out), .add_ovf(add_ovf), .add_unf(add_unf),
    .out_valid(out_valid), .z_re(z_re), .z_im(z_im), .ovf(ovf), .unf(unf),
    .state(state), .ret_cm(ret_cm), .ret_ad(ret_ad),
    .rtl_ps_q(ps_q), .rtl_n_q(n_q), .rtl_n_ctr(n_ctr), .rtl_m_q(m_q), .rtl_j_ctr(j_ctr),
    .rtl_sigma_q(sigma_q), .rtl_t_mpf_q(t_mpf_q), .rtl_inv_re_q(inv_re_q),
    .rtl_inv_im_q(inv_im_q), .rtl_invnp2_q(invnp2_q), .rtl_sigma1_q(sigma1_q),
    .rtl_c2r_q(c2r_q), .rtl_acc_r(acc_r), .rtl_acc_i(acc_i), .rtl_p_r(p_r), .rtl_p_i(p_i),
    .rtl_u_r(u_r), .rtl_u_i(u_i), .rtl_x_r(x_r), .rtl_x_i(x_i), .rtl_bern_q(bern_q),
    .rtl_cma_r(cma_r), .rtl_cma_i(cma_i), .rtl_cmb_r(cmb_r), .rtl_cmb_i(cmb_i),
    .rtl_cmr_r(cmr_r), .rtl_cmr_i(cmr_i), .rtl_t1(t1), .rtl_t2(t2), .rtl_t3(t3), .rtl_t4(t4),
    .rtl_ovf_r(ovf_r), .rtl_unf_r(unf_r)
);
