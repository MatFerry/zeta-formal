// Replays one end-to-end point on zeta_em_e2e in Verilator, with the
// controller checker bound in. Inputs are random between accepted requests,
// as they are free in the formal runs. See run_point.sh. With ZETA_SIGN_BOX
// the harness makes its six requests itself; the replay waits for all six
// results and a few idle cycles after them.
`ifndef ZETA_SIGN_BOX
  `define ZETA_SIGN_BOX 0
`endif
`ifndef ZETA_CERTIFY_OFFLINE
  `define ZETA_CERTIFY_OFFLINE 0
`endif
`ifndef ZETA_ONE_REQUEST
  `define ZETA_ONE_REQUEST 0
`endif
`ifndef ZETA_RH_PATH
  `define ZETA_RH_PATH 0
`endif
`ifndef ZETA_PATH_STEPS
  `define ZETA_PATH_STEPS 4
`endif
// With ZETA_RH_PATH the harness walks its path from the point; the replay
// prints each request and stops a few cycles after the path ends.
// ZETA_SIM_VCD="<path>" dumps every signal of the run to that VCD file (see
// trace_snapshot.py). The off-line certificate mode accepts one request only.
// +zeta_sigma=<hex> and +zeta_t=<hex> replace ZETA_SIGMA_LO and ZETA_T_LO as
// the point driven, so one build over a box runs every start in it (run_point.sh,
// ZETA_PATH_BOX and ZETA_SIM_STARTS).
// With ZETA_PATH_ORACLE (the stage-3 oracle in place of the datapath) the
// datapath's own counters are not there; they print as 0.
`ifdef ZETA_PATH_ORACLE
  `define TB_DUT_STATE 0
  `define TB_ENTRY_CNT 0
  `define TB_BERN_CNT 0
`else
  `define TB_DUT_STATE dut.dut.state
  `define TB_ENTRY_CNT dut.dut.u_ctrl_checker.entry_cnt
  `define TB_BERN_CNT dut.dut.u_ctrl_checker.bern_cnt
`endif
module tb_point;
  localparam int unsigned RESULTS = `ZETA_SIGN_BOX ? 6 : (`ZETA_CERTIFY_OFFLINE || `ZETA_ONE_REQUEST) ? 1 : 2;
  // Six requests at N_MAX = 9118 need up to 6 * (7000 + 60 * N_MAX) cycles
  // with margin over the DUT latency. Leave room to sample the final box checks.
  // A path makes up to 2 * ZETA_PATH_STEPS + 1 requests; its cap is the
  // harness allowance at N_MAX plus margin.
  localparam int unsigned MAX_CYCLES =
      `ZETA_SIGN_BOX ? 3_400_000 :
      `ZETA_RH_PATH ? (2 * `ZETA_PATH_STEPS + 2) * (7000 + 60 * 9118) + 64 : 2_000_000;
  logic clk = 0, rst_n = 0;
  logic [31:0] sigma_raw = 0, t_raw = 0;
  int unsigned results = 0, cycle = 0, last = 0, done_at = 0;
  logic [31:0] point_sigma = `ZETA_SIGMA_LO, point_t = `ZETA_T_LO;
  initial begin
    if ($value$plusargs("zeta_sigma=%h", point_sigma))
      $display("START sigma_raw=%h", point_sigma);
    if ($value$plusargs("zeta_t=%h", point_t))
      $display("START t_raw=%h", point_t);
  end

  zeta_em_e2e dut (.*);

  always #5 clk = ~clk;
`ifdef ZETA_SIM_VCD
  initial begin
    $dumpfile(`ZETA_SIM_VCD);
    $dumpvars(0, tb_point);
  end
`endif

  initial begin
    repeat (5) @(posedge clk);
    // Release reset before the falling edge that drives the first request.
    #1 rst_n = 1;
  end

  always @(negedge clk) begin
    if (rst_n && dut.start_ready) begin
      sigma_raw = point_sigma;
      t_raw     = point_t;
    end else begin
      sigma_raw = $urandom;
      t_raw     = $urandom;
    end
  end

  always @(posedge clk) if (rst_n) begin
    cycle <= cycle + 1;
    if (cycle == MAX_CYCLES - 1) begin
      if (`ZETA_RH_PATH)
        $fatal(1, "Path not finished after %0d results and %0d cycles (moves=%0d, probe=%b, N=%0d)",
               results, MAX_CYCLES, dut.path_moves, dut.path_probe, dut.n_latched);
      else
        $fatal(1, "Only %0d of %0d results after %0d cycles (N=%0d, state=%0d)",
               results, RESULTS, MAX_CYCLES, dut.n_latched, `TB_DUT_STATE);
    end
    if (`ZETA_RH_PATH && dut.out_valid)
      $display("PATH request sigma_raw=%h t_raw=%h probe=%b move=%0d",
               dut.sigma_latched, dut.path_t, dut.path_probe, dut.path_moves);
    if (dut.out_valid) begin
      $display("RESULT %0d latency=%0d N=%0d z_re=%h z_im=%h below_eps=%b sigma_steps_from_half=%0d ovf=%b unf=%b entry_beats=%0d bern_beats=%0d cycle=%0d",
               results, cycle - last, dut.n_latched, dut.z_re, dut.z_im, dut.below_eps,
               dut.sigma_delta_raw, dut.ovf, dut.unf,
               `TB_ENTRY_CNT, `TB_BERN_CNT, cycle);
      last <= cycle;
      results <= results + 1;
      if (!`ZETA_RH_PATH && results == RESULTS - 1) done_at <= cycle;
    end
    if (`ZETA_RH_PATH) begin
      if ((dut.path_done || dut.path_lost) && done_at == 0) done_at <= cycle;
      if (done_at != 0 && cycle == done_at + 4) begin
        $display("PATH end done=%b converged=%b lost=%b moves=%0d candidate sigma_raw=%h t_raw=%h",
                 dut.path_done, dut.path_converged, dut.path_lost, dut.path_moves,
                 dut.path_sigma, dut.path_t);
        $finish;
      end
    end
    // Let the sign-box assertions, which look at the stored corners in the
    // cycle after the last result, run before finishing.
    if (!`ZETA_RH_PATH && results == RESULTS && cycle == done_at + 4) begin
      if (`ZETA_SIGN_BOX)
        $display("BOX opposite across sigma at T_LO=%b at T_HI=%b, across t=%b, done=%b",
                 dut.opposite_t_lo, dut.opposite_t_hi, dut.opposite_mid, dut.box_done);
      $finish;
    end
  end
endmodule
