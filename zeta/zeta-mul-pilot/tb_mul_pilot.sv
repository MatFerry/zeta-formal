// Replays a single fixed request through the concrete M=2 Z64 design.
// Compile with -DMUL_REAL -DZETA_EM_M=2 -DZETA_ROM_BIND=1 and --assert.
module tb_mul_pilot;
  logic clk = 0, rst_n = 0;
  always #5 clk = !clk;
  mul_pilot dut(.*);
  initial begin
    repeat(5) @(posedge clk);
    #1 rst_n = 1;
    repeat(2674) @(posedge clk);
    if (!dut.e2e.offline_certificate.completed) $fatal(1,"no result");
    $display("Fixed request completed. Check assertion diagnostics.");
    $finish;
  end
  always @(posedge clk) if (rst_n && dut.e2e.out_valid)
    $display("age=%0d certified=%b z_re=%h z_im=%h",dut.age,dut.certified,dut.e2e.z_re,dut.e2e.z_im);
endmodule
