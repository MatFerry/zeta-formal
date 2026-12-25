// The signed components and unsigned error share one positive dyadic scale.
// The caller supplies that scale and proves the integer encodings are exact.
// An independent reference must certify that the analytic interval contains
// the chosen component of exact zeta(sigma + i*t). Jasper checks only the
// bit-vector implication below. No real or floating-point arithmetic is used.
module zeta_grid_zero_theorem (
    input logic                clk,
    input logic [31:0]         sigma_raw,
    input logic [31:0]         t_raw,
    input logic signed [127:0] rtl_component,
    input logic signed [127:0] analytic_lo,
    input logic signed [127:0] analytic_hi,
    input logic [127:0]        error_bound
);
  logic legal_grid, off_line;
  logic signed [128:0] rtl_wide, lo_wide, hi_wide;
  logic [128:0] error_wide;

  function automatic logic [128:0] magnitude(input logic signed [128:0] value);
    return value[128] ? $unsigned(-value) : $unsigned(value);
  endfunction

  assign legal_grid = sigma_raw > 32'd0 && sigma_raw < 32'd65536 &&
                      t_raw <= 32'h7fff_ffff;
  assign off_line = sigma_raw != 32'h0000_8000;

  // Widen before subtraction and absolute value so opposite-sign extremes
  // and the minimum signed component keep their exact magnitudes.
  assign rtl_wide = {rtl_component[127], rtl_component};
  assign lo_wide = {analytic_lo[127], analytic_lo};
  assign hi_wide = {analytic_hi[127], analytic_hi};
  assign error_wide = {1'b0, error_bound};

  a_grid_legal: assume property (@(posedge clk) legal_grid);
  a_offline_interval_ordered: assume property (@(posedge clk)
      off_line |-> analytic_lo <= analytic_hi);
  a_offline_lo_within_error: assume property (@(posedge clk)
      off_line |-> magnitude(lo_wide - rtl_wide) <= error_wide);
  a_offline_hi_within_error: assume property (@(posedge clk)
      off_line |-> magnitude(hi_wide - rtl_wide) <= error_wide);
  a_offline_rtl_margin: assume property (@(posedge clk)
      off_line |-> magnitude(rtl_wide) > error_wide);

  ap_grid_no_offline_zero: assert property (@(posedge clk)
      off_line |-> (analytic_lo > 128'sd0 || analytic_hi < 128'sd0));

  cp_grid_positive_interval: cover property (@(posedge clk)
      legal_grid && off_line && error_bound != '0 && analytic_lo < analytic_hi &&
      analytic_lo > 128'sd0);
  cp_grid_negative_interval: cover property (@(posedge clk)
      legal_grid && off_line && error_bound != '0 && analytic_lo < analytic_hi &&
      analytic_hi < 128'sd0);
endmodule
