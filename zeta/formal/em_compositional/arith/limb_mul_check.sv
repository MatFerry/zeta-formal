// limb_mul with its multiplier tiles abstracted.
//
// The tiles (mul_tile) are black boxes: their products are free values. What
// is checked is everything limb_mul adds around them, for every operand pair
// and every tile output:
//
//   ap_tile_operands    tile (i, j) multiplies limb i of a by limb j of b;
//   ap_product_is_sum   TREE_LEVELS cycles after the tile outputs, product
//                       equals sum_ij p_ij * 2^(TW*(i+j)) modulo 2^(2*WIDTH);
//   ap_valid_latency    out_valid is in_valid delayed by LATENCY cycles.
//
// Together with "each tile returns a_i * b_j after TILE_LATENCY cycles"
// (true of rtl/arch/generic-sim/mul_tile.sv by construction; an FPGA tile
// needs its own proof) and the schoolbook identity sum_ij a_i b_j 2^(TW(i+j))
// = a * b (formal/em_compositional/lean_hardy/LimbMul.lean), this gives
// product = a * b, with no multiplier in the formal model.
`ifndef ZETA_LIMBS
  `define ZETA_LIMBS 1
`endif

module limb_mul_check_top #(
    parameter int unsigned LIMBS = `ZETA_LIMBS,
    parameter int unsigned LIMBW = 64,
    parameter int unsigned TW = 32,
    parameter int unsigned TILE_LATENCY = 2,
    localparam int unsigned WIDTH = LIMBS * LIMBW
) (
    input logic             clk,
    input logic             rst_n,
    input logic             in_valid,
    input logic [WIDTH-1:0] a,
    input logic [WIDTH-1:0] b
);
  logic out_valid;
  logic [2*WIDTH-1:0] product;

  limb_mul #(.LIMBS(LIMBS), .LIMBW(LIMBW), .TW(TW), .TILE_LATENCY(TILE_LATENCY)) dut (
      .clk, .rst_n, .in_valid, .a, .b, .out_valid, .product
  );

  localparam int unsigned NT = WIDTH / TW;
  localparam int unsigned NPP = NT * NT;
  localparam int unsigned TREE_LEVELS = $clog2(NPP);
  localparam int unsigned LATENCY = TILE_LATENCY + TREE_LEVELS;

  // Tile ports, read through the hierarchy so the tiles can be black boxes.
  logic [NPP-1:0][TW-1:0] tile_a, tile_b;
  logic [NPP-1:0][2*TW-1:0] tile_p;
  for (genvar gi = 0; gi < int'(NT); gi++) begin : gen_row
    for (genvar gj = 0; gj < int'(NT); gj++) begin : gen_col
      assign tile_a[gi*NT+gj] = dut.gen_row[gi].gen_col[gj].u_tile.a;
      assign tile_b[gi*NT+gj] = dut.gen_row[gi].gen_col[gj].u_tile.b;
      // limb_mul's own copy of the tile output (pp is wired to u_tile.p).
      assign tile_p[gi*NT+gj] = dut.pp[gi*NT+gj];
      ap_tile_operands: assert property (@(posedge clk)
          tile_a[gi*NT+gj] == a[gi*TW+:TW] && tile_b[gi*NT+gj] == b[gj*TW+:TW]);
    end
  end

  // The shifted sum of the current tile outputs, delayed through the tree.
  function automatic logic [2*WIDTH-1:0] shifted_sum(input logic [NPP-1:0][2*TW-1:0] p);
    logic [2*WIDTH-1:0] sum;
    sum = '0;
    for (int i = 0; i < int'(NT); i++)
      for (int j = 0; j < int'(NT); j++)
        sum += (2*WIDTH)'(p[i*NT+j]) << (TW * (i + j));
    return sum;
  endfunction

  logic [TREE_LEVELS-1:0][2*WIDTH-1:0] expected;
  logic [LATENCY-1:0] valid_d;
  logic [TREE_LEVELS:0] warm;  // cycles since reset, saturating
  always_ff @(posedge clk) begin
    expected[0] <= shifted_sum(tile_p);
    for (int l = 1; l < int'(TREE_LEVELS); l++) expected[l] <= expected[l-1];
    if (!rst_n) begin
      valid_d <= '0;
      warm    <= '0;
    end else begin
      valid_d <= {valid_d[LATENCY-2:0], in_valid};
      if (!warm[TREE_LEVELS]) warm <= warm + 1'b1;
    end
  end

  // The tree registers are not reset, so the check starts once the first
  // TREE_LEVELS cycles have flushed them.
  // Properties are Boolean (no |->) so that the yosys-slang flow in ../oss
  // reads this file unchanged.
  ap_product_is_sum: assert property (@(posedge clk) disable iff (!rst_n)
      warm < (TREE_LEVELS + 1)'(TREE_LEVELS) || product == expected[TREE_LEVELS-1]);
  ap_valid_latency: assert property (@(posedge clk) disable iff (!rst_n)
      out_valid == valid_d[LATENCY-1]);
  cp_result: cover property (@(posedge clk) disable iff (!rst_n) out_valid);
endmodule
