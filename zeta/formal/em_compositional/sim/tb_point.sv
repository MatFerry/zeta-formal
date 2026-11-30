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
// ZETA_SIM_VCD="<path>" dumps every signal of the run to that VCD file (see
// trace_snapshot.py). The off-line certificate mode accepts one request only.
module tb_point;
  localparam int unsigned RESULTS = `ZETA_SIGN_BOX ? 6 : `ZETA_CERTIFY_OFFLINE ? 1 : 2;
  // Six requests at N_MAX = 9118 need up to 6 * (7000 + 60 * N_MAX) cycles
  // with margin over the DUT latency. Leave room to sample the final box checks.
  localparam int unsigned MAX_CYCLES = `ZETA_SIGN_BOX ? 3_400_000 : 2_000_000;
  logic clk = 0, rst_n = 0;
  logic [31:0] sigma_raw = 0, t_raw = 0;
  int unsigned results = 0, cycle = 0, last = 0, done_at = 0;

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
      sigma_raw = `ZETA_SIGMA_LO;
      t_raw     = `ZETA_T_LO;
    end else begin
      sigma_raw = $urandom;
      t_raw     = $urandom;
    end
  end

  always @(posedge clk) if (rst_n) begin
    cycle <= cycle + 1;
    if (cycle == MAX_CYCLES - 1)
      $fatal(1, "Only %0d of %0d results after %0d cycles (N=%0d, state=%0d)",
             results, RESULTS, MAX_CYCLES, dut.n_latched, dut.dut.state);
    if (dut.out_valid) begin
      $display("RESULT %0d latency=%0d N=%0d z_re=%h z_im=%h below_eps=%b sigma_steps_from_half=%0d ovf=%b unf=%b entry_beats=%0d bern_beats=%0d cycle=%0d",
               results, cycle - last, dut.n_latched, dut.z_re, dut.z_im, dut.below_eps,
               dut.sigma_delta_raw, dut.ovf, dut.unf,
               dut.dut.u_ctrl_checker.entry_cnt, dut.dut.u_ctrl_checker.bern_cnt, cycle);
      last <= cycle;
      results <= results + 1;
      if (results == RESULTS - 1) done_at <= cycle;
    end
    // Let the sign-box assertions, which look at the stored corners in the
    // cycle after the last result, run before finishing.
    if (results == RESULTS && cycle == done_at + 4) begin
      if (`ZETA_SIGN_BOX)
        $display("BOX opposite across sigma at T_LO=%b at T_HI=%b, across t=%b, done=%b",
                 dut.opposite_t_lo, dut.opposite_t_hi, dut.opposite_mid, dut.box_done);
      $finish;
    end
  end
endmodule
