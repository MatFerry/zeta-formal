// Open-source stand-in for a black-boxed mul_tile: same ports, and the
// product is a free value each cycle. JasperGold black-boxes the real tile
// instead (run.tcl, kind limb_mul). The free value goes through a register:
// with a combinational (* anyseq *) output the yosys-slang flow disagreed
// with Verilator about the reduction tree, while the registered form agrees
// and loses no generality (any sequence of tile outputs is still possible).
module mul_tile #(
    parameter int unsigned TW = 32,
    parameter int unsigned LATENCY = 2
) (
    input  logic              clk,
    input  logic [TW-1:0]     a,
    input  logic [TW-1:0]     b,
    output logic [2*TW-1:0]   p
);
  (* anyseq *) logic [2*TW-1:0] p_next;
  always_ff @(posedge clk) p <= p_next;
endmodule
