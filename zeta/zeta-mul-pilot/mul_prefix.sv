// Necessary condition on a full (WA+WB)-bit product. Only K by K multiplication.
// X, Y and P must belong to the same transaction. No saturation or rounding.
// Gate 'ok' on use AND fits in the caller. Check fits as a separate assertion.
// Drop counts of WA-K and WB-K select ordinary fixed MSBs. Smaller counts
// select a lower slice, provided all omitted high magnitude bits are zero.
module mul_prefix #(
    parameter integer WA = 120, WB = 120, K = 32,
    parameter bit SA = 1, SB = 1
) (
    input wire [WA-1:0] x,
    input wire [WB-1:0] y,
    input wire [WA+WB-1:0] p,
    input wire [7:0] drop_a, drop_b,
    output wire fits, ok
);
  localparam integer PW = WA+WB;
  localparam logic [7:0] MAX_A = 8'(WA-K), MAX_B = 8'(WB-K);
  if (K < 1 || K > WA || K > WB || WA > 255 || WB > 255) begin : invalid
    initial $fatal(1, "Require 1 <= K <= min(WA, WB) and operands <= 255 bits");
  end
  wire nx = SA && x[WA-1];
  wire ny = SB && y[WB-1];
  wire neg = nx ^ ny;
  wire [WA-1:0] ax = nx ? ~x + 1'b1 : x;
  wire [WB-1:0] by = ny ? ~y + 1'b1 : y;
  wire [PW-1:0] mag = neg ? ~p + 1'b1 : p;
  wire [WA-1:0] xa = ax >> drop_a;
  wire [WB-1:0] yb = by >> drop_b;
  wire [K-1:0] a = xa[K-1:0];
  wire [K-1:0] b = yb[K-1:0];
  assign fits = (drop_a <= MAX_A) && (drop_b <= MAX_B) &&
                xa == {{WA-K{1'b0}},a} && yb == {{WB-K{1'b0}},b};
  wire [8:0] drop = {1'b0,drop_a} + {1'b0,drop_b};
  wire [PW-1:0] q = mag >> drop;
  wire [2*K-1:0] base = a*b;
  // floor((a+u)*(b+v)) <= a*b+a+b for u,v in [0,1).
  wire [2*K-1:0] upper = base + {{K{1'b0}},a} + {{K{1'b0}},b};
  wire signs_ok = !(SA || SB) || p[PW-1] == neg;
  assign ok = (x == 0 || y == 0) ? (p == 0) :
              ((p != 0) && signs_ok && q >= {{PW-2*K{1'b0}},base} &&
               q <= {{PW-2*K{1'b0}},upper});
endmodule
