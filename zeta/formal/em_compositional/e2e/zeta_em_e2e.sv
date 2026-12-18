// End-to-end Z64 harness for euler_maclaurin_top with a selectable input box.
//
// Derived from formal/euler_maclaurin/zeta_em_formal.sv (driver, host payload
// functions and the main property are unchanged). What is added:
//   - the accepted request is confined to [SIGMA_LO, SIGMA_HI] x [T_LO, T_HI];
//     a bound pair that is equal makes that input a constant, so one point
//     folds to a fully concrete run and a narrow box is a small symbolic one;
//   - the ln(n) ROM can be a slice holding only the rows the box reaches
//     (ZETA_ENTRY_ROWS, written by gen_jobs.py);
//   - ap_matches_golden compares the packed output to the bit-true Python
//     output at a fixed input;
//   - ap_flags_clear checks sticky flags, and ap_result_normalized checks
//     the mantissas of finite, nonzero results;
//   - ZETA_SIGN_BOX=1 evaluates six points in a fixed box: four corners (SIGMA_LO,
//     T_LO), (SIGMA_HI, T_LO), (SIGMA_LO, T_HI), (SIGMA_HI, T_HI), and the
//     two points (SIGMA_MID, T_LO), (SIGMA_MID, T_HI) on the middle column,
//     SIGMA_MID = (SIGMA_LO + SIGMA_HI) / 2. It checks the exact packed-word
//     dot product Re(a * conj(b)) < 0 across each row and the middle column.
//     ZETA_BOX_EXPECT_RE/IM optionally supply all six golden results.
//   - ZETA_SYMBOLIC_BOX=1 samples the raw ports once after reset as the center
//     sigma and lower t. It evaluates the same six positions at center +/-
//     one sigma step and at t and t+1, then checks the chosen center if all
//     three dot products are negative. The test concerns the RTL endpoints.
//   - ZETA_CERTIFY_OFFLINE=1 evaluates one request from an off-line tile and
//     checks a signed component enclosure and a strict magnitude margin over
//     the certificate's analytic error bound.
//   - ZETA_ONE_REQUEST=1 (point and window runs) accepts one request only,
//     as the certificate mode does. Without it the harness asks again as soon
//     as a result is out, so an unbounded proof covers every later request
//     too; the snapshot point jobs of a path plan set it (run.tcl, for a
//     point-mode snapshot), so their proof ends with the first result.
//   - ZETA_RH_PATH=1 walks a Newton path from a start point sampled once in
//     the input box. Each step asks for zeta at the point and at the point one
//     sigma step to the right; the difference stands in for zeta', and the
//     path moves by the rounded quotient zeta/zeta'. It ends at the grid point
//     the path stops on, the candidate. When the start is a counterexample of
//     ap_small_implies_near_half (small result off the line), the candidate
//     must be on the line. See the "RH path" block at the end of the module.
`ifndef ZETA_SIGMA_LO
  `define ZETA_SIGMA_LO 32'h0000_0001
`endif
`ifndef ZETA_SIGMA_HI
  `define ZETA_SIGMA_HI 32'h0000_ffff
`endif
`ifndef ZETA_T_LO
  `define ZETA_T_LO 32'h0000_0000
`endif
`ifndef ZETA_T_HI
  `define ZETA_T_HI 32'h7fff_ffff
`endif
`ifndef ZETA_EPS_EXP
  `define ZETA_EPS_EXP (-16)
`endif
// ZETA_SIGMA_TOLERANCE_DEFAULTED tells a sigma tolerance that follows
// ZETA_EPS_EXP from one that was given (ZETA_ASSUME_XI_COLUMN needs the latter).
`ifndef ZETA_EPS_FROM_RE_ONEHALF_EXP
  `define ZETA_EPS_FROM_RE_ONEHALF_EXP EPS_EXP
  `define ZETA_SIGMA_TOLERANCE_DEFAULTED 1
`else
  `define ZETA_SIGMA_TOLERANCE_DEFAULTED 0
`endif
`ifndef ZETA_SIGN_BOX
  `define ZETA_SIGN_BOX 0
`endif
`ifndef ZETA_SYMBOLIC_BOX
  `define ZETA_SYMBOLIC_BOX 0
`endif
`ifndef ZETA_CERTIFY_OFFLINE
  `define ZETA_CERTIFY_OFFLINE 0
`endif
`ifndef ZETA_ONE_REQUEST
  `define ZETA_ONE_REQUEST 0
`endif
`ifndef ZETA_CERT_COMPONENT
  `define ZETA_CERT_COMPONENT 0
`endif
`ifndef ZETA_CERT_NEGATIVE
  `define ZETA_CERT_NEGATIVE 0
`endif
// ZETA_CERT_ON_LINE=1: the certificate tile is the point column sigma = 1/2
// itself (one sigma value), for the sign of Hardy's Z there
// (rh_cert_plan.py): the same window assertions, on an on-line request.
`ifndef ZETA_CERT_ON_LINE
  `define ZETA_CERT_ON_LINE 0
`endif
`ifndef ZETA_CERT_RTL_LO
  `define ZETA_CERT_RTL_LO '0
`endif
`ifndef ZETA_CERT_RTL_HI
  `define ZETA_CERT_RTL_HI '0
`endif
`ifndef ZETA_CERT_ERROR
  `define ZETA_CERT_ERROR '0
`endif
`ifndef ZETA_RH_PATH
  `define ZETA_RH_PATH 0
`endif
// ZETA_ASSUME_SYMMETRY=1 adds a_symmetry_functional_equation: requests are
// confined to sigma >= 1/2 from t = 10 up. See the assumption for what it
// rests on. Point and window runs only.
`ifndef ZETA_ASSUME_SYMMETRY
  `define ZETA_ASSUME_SYMMETRY 0
`endif
// ZETA_ASSUME_XI_COLUMN=1 adds a_xi_monotone_column: from t = 10 up, requests
// are confined to sigma <= 1/2 + 2**ZETA_EPS_FROM_RE_ONEHALF_EXP, the first
// column right of the sigma tolerance. Rests on a Lean theorem (bounded H) and
// on known zeros, not on RH: see the assumption.
// ZETA_XI_CLAIM_EPS_EXP is a conditional target for the omitted columns.
// Applying it to RTL requires a separate uniform error bound. ZETA_EPS_EXP
// must exceed it by the stated lift. Set ZETA_EPS_FROM_RE_ONEHALF_EXP
// explicitly so the lift leaves the sigma tolerance fixed.
`ifndef ZETA_ASSUME_XI_COLUMN
  `define ZETA_ASSUME_XI_COLUMN 0
`endif
`ifndef ZETA_XI_CLAIM_EPS_EXP
  `define ZETA_XI_CLAIM_EPS_EXP EPS_EXP
`endif
// ZETA_CEX_WITNESS=1 adds two registers holding the request of the transaction
// in flight (cex_witness.sigma, cex_witness.t), for the counterexample loop of
// run.tcl (ZETA_CEX_LOOP) to read from a trace. Point and window runs only;
// off by default so that the register list of the snapshot tools is unchanged.
`ifndef ZETA_CEX_WITNESS
  `define ZETA_CEX_WITNESS 0
`endif
// Moves the path may make before it stops on the point it has reached.
`ifndef ZETA_PATH_STEPS
  `define ZETA_PATH_STEPS 4
`endif
// ZETA_PATH_ORACLE=1 (with ZETA_RH_PATH=1, set by run.tcl for ZETA_PATH_PLAN)
// replaces euler_maclaurin_top by zeta_path_oracle, generated from a path
// plan by formal/em_compositional/rh_path_plan.py oracle: it answers each
// request with the RTL word listed for that point (each one proved by its own
// stage-2 job), asserts that every request is listed (ap_oracle_hit), and
// assumes the start is one of the listed counterexamples. The walk then takes
// a few dozen cycles per request instead of thousands.
`ifdef ZETA_PATH_ORACLE
  `define ZETA_HAS_PATH_ORACLE 1
`else
  `define ZETA_HAS_PATH_ORACLE 0
`endif
// ZETA_PATH_CANDIDATE_T=32'h<t_raw>: the one height every path from the start
// set must end on (ap_path_one_candidate). Unset, the candidate is only covered.
`ifdef ZETA_PATH_CANDIDATE_T
  `define ZETA_HAS_PATH_CANDIDATE 1
`else
  `define ZETA_HAS_PATH_CANDIDATE 0
  `define ZETA_PATH_CANDIDATE_T '0
`endif
// Six packed words per component, request r in bits [87*r +: 87].
`ifdef ZETA_BOX_EXPECT_RE
  `define ZETA_HAS_BOX_EXPECT 1
`else
  `define ZETA_HAS_BOX_EXPECT 0
  `define ZETA_BOX_EXPECT_RE '0
  `define ZETA_BOX_EXPECT_IM '0
`endif
// ZETA_EXPECT_EM_M: the M the ZETA_EXPECT_* words were made with (default 50).
`ifndef ZETA_EXPECT_EM_M
  `define ZETA_EXPECT_EM_M 50
`endif
`ifdef ZETA_EXPECT_RE
  `define ZETA_HAS_EXPECT 1
`else
  `define ZETA_HAS_EXPECT 0
  `define ZETA_EXPECT_RE '0
  `define ZETA_EXPECT_IM '0
`endif
// ZETA_ENTRY_ROWS=<rows> selects sim_build/zeta_compositional/rom/entries_<rows>.mem,
// the first <rows> lines of the released table. Unset, the full table is used.
`ifdef ZETA_ENTRY_ROWS
  `define ZETA_ENTRIES_FILE `"sim_build/zeta_compositional/rom/entries_`ZETA_ENTRY_ROWS.mem`"
`else
  `define ZETA_ENTRY_ROWS 9119
  `define ZETA_ENTRIES_FILE "sim_build/zeta_formal/entries_released.mem"
`endif
// ZETA_EM_M=<M>, 1 to 50: the number of Bernoulli correction terms, the first
// M rows of bern.mem. N still follows the M = 50 rule in host_n, so a smaller
// M only shortens the tail (98 + 55*N + 130*M cycles to the result). The
// golden words (ZETA_EXPECT_*, ZETA_BOX_EXPECT_*) and the snapshot files were
// made with M = 50.
`ifndef ZETA_EM_M
  `define ZETA_EM_M 50
`endif

module zeta_em_e2e #(
    parameter logic [31:0] SIGMA_LO = `ZETA_SIGMA_LO,
    parameter logic [31:0] SIGMA_HI = `ZETA_SIGMA_HI,
    parameter logic [31:0] T_LO = `ZETA_T_LO,
    parameter logic [31:0] T_HI = `ZETA_T_HI,
    parameter int EPS_EXP = `ZETA_EPS_EXP,
    parameter int EPS_FROM_RE_ONEHALF_EXP = `ZETA_EPS_FROM_RE_ONEHALF_EXP,
    parameter bit HAS_EXPECT = `ZETA_HAS_EXPECT,
    parameter logic [86:0] EXPECT_RE = `ZETA_EXPECT_RE,
    parameter logic [86:0] EXPECT_IM = `ZETA_EXPECT_IM,
    parameter bit SIGN_BOX = `ZETA_SIGN_BOX,
    parameter bit HAS_BOX_EXPECT = `ZETA_HAS_BOX_EXPECT,
    parameter logic [6*87-1:0] BOX_EXPECT_RE = `ZETA_BOX_EXPECT_RE,
    parameter logic [6*87-1:0] BOX_EXPECT_IM = `ZETA_BOX_EXPECT_IM,
    parameter bit SYMBOLIC_BOX = `ZETA_SYMBOLIC_BOX,
    parameter bit CERTIFY_OFFLINE = `ZETA_CERTIFY_OFFLINE,
    parameter int CERT_COMPONENT = `ZETA_CERT_COMPONENT,
    parameter int CERT_NEGATIVE = `ZETA_CERT_NEGATIVE,
    parameter bit CERT_ON_LINE = `ZETA_CERT_ON_LINE,
    parameter logic [86:0] CERT_RTL_LO = `ZETA_CERT_RTL_LO,
    parameter logic [86:0] CERT_RTL_HI = `ZETA_CERT_RTL_HI,
    parameter logic [86:0] CERT_ERROR = `ZETA_CERT_ERROR,
    parameter bit ASSUME_SYMMETRY = `ZETA_ASSUME_SYMMETRY,
    parameter bit ASSUME_XI_COLUMN = `ZETA_ASSUME_XI_COLUMN,
    parameter int XI_CLAIM_EPS_EXP = `ZETA_XI_CLAIM_EPS_EXP,
    parameter bit CEX_WITNESS = `ZETA_CEX_WITNESS,
    parameter bit RH_PATH = `ZETA_RH_PATH,
    parameter bit PATH_ORACLE = `ZETA_HAS_PATH_ORACLE,
    parameter int PATH_STEPS = `ZETA_PATH_STEPS,
    parameter bit HAS_PATH_CANDIDATE = `ZETA_HAS_PATH_CANDIDATE,
    parameter logic [31:0] PATH_CANDIDATE_T = `ZETA_PATH_CANDIDATE_T
) (
    input logic clk,
    input logic rst_n,
    input logic [31:0] sigma_raw,
    input logic [31:0] t_raw
);
  localparam int WIDTH = 64;
  localparam int EXPW = 20;
  localparam int MPW = WIDTH + EXPW + 3;
  // bern.mem holds BERN_ROWS rows; the DUT is sent the first M of them.
  localparam int BERN_ROWS = 50;
  localparam int M = `ZETA_EM_M;
  localparam int N_MIN = 38;
  localparam int N_MAX = 9118;
  localparam int ENTRY_ROWS = `ZETA_ENTRY_ROWS;
  localparam int ENTRY_COUNT_W = $clog2(N_MAX + 3);
  localparam int BERN_COUNT_W = $clog2(M + 1);
  localparam logic [31:0] SIGMA_HALF = 32'h0000_8000;
  // The distance is an integer number of Q16.16 steps. For a tolerance
  // below one step only zero qualifies, and 2^32 steps covers every distance.
  localparam int SIGMA_EPS_RAW_EXP =
      (EPS_FROM_RE_ONEHALF_EXP <= -16) ? 0 :
      (EPS_FROM_RE_ONEHALF_EXP >= 16) ? 32 : EPS_FROM_RE_ONEHALF_EXP + 16;
  localparam logic [32:0] SIGMA_EPS_RAW = 33'd1 << SIGMA_EPS_RAW_EXP;
  localparam logic [MPW-1:0] MPF_ZERO = {3'b010, {(WIDTH + EXPW){1'b0}}};
  // Z64 host select_nm coefficient r/(2*pi) at 60 fractional bits. See
  // formal/euler_maclaurin/gen_tables.py, which checks it against the host.
  localparam logic [58:0] N_FACTOR = 59'h46f057ef67cc9a1;
  localparam bit SIGMA_FIXED = SIGMA_LO == SIGMA_HI;
  localparam bit T_FIXED = T_LO == T_HI;
  localparam int SIGN_BIT = WIDTH + EXPW;
  localparam int ZERO_BIT = WIDTH + EXPW + 1;
  localparam int SPECIAL_BIT = WIDTH + EXPW + 2;
  localparam logic [31:0] SIGMA_MID = (SIGMA_LO + SIGMA_HI) / 2;
  localparam int BOX_REQUESTS = 6;
  localparam bit BOX_MODE = SIGN_BOX || SYMBOLIC_BOX;

  if (M < 1 || M > BERN_ROWS) begin : invalid_em_m
    $error("ZETA_EM_M must be between 1 and 50, the rows of bern.mem");
  end
  if ((HAS_EXPECT && `ZETA_EXPECT_EM_M != M) || (HAS_BOX_EXPECT && M != BERN_ROWS)) begin : em_m_golden
    $error("ZETA_EXPECT_* were made with ZETA_EXPECT_EM_M and ZETA_BOX_EXPECT_* with ZETA_EM_M=50; this harness has another M");
  end

  function automatic int msb_index(input logic [63:0] value);
    int index;
    index = 0;
    for (int i = 0; i < 64; i++) begin
      if (value[i]) index = i;
    end
    return index;
  endfunction

  function automatic logic [MPW-1:0] fixed_to_mpf(input logic [31:0] raw);
    int index;
    logic [WIDTH-1:0] mantissa;
    if (raw == 0) return MPF_ZERO;
    index = msb_index({32'b0, raw});
    mantissa = WIDTH'(raw) << (WIDTH - 1 - index);
    return {3'b000, EXPW'(index + 1 - 16), mantissa};
  endfunction

  // Encode -numerator/denominator with the host's round-to-nearest-even MPF.
  // For legal Q16.16 inputs, denominator < 2^62 and the normalized
  // numerator before division is < denominator * 2^64.
  function automatic logic [MPW-1:0] negative_ratio_mpf(
      input logic [63:0] numerator, denominator
  );
    int power, exponent;
    logic [127:0] scaled;
    logic [WIDTH:0] quotient;
    logic [63:0] remainder;
    logic [64:0] twice_remainder;

    if (numerator == 0 || denominator == 0) return MPF_ZERO;
    power = msb_index(numerator) - msb_index(denominator);
    if (power >= 0 ? numerator < (denominator << power)
                   : (numerator << -power) < denominator) begin
      power -= 1;
    end
    exponent = power + 1;
    scaled = 128'(numerator) << (WIDTH - exponent);
    quotient = (WIDTH + 1)'(scaled / 128'(denominator));
    remainder = 64'(scaled - 128'(quotient) * 128'(denominator));
    twice_remainder = {remainder, 1'b0};
    if (twice_remainder > {1'b0, denominator} ||
        (twice_remainder == {1'b0, denominator} && quotient[0])) begin
      quotient += 1'b1;
    end
    if (quotient[WIDTH]) begin
      quotient >>= 1;
      exponent += 1;
    end
    return {3'b001, EXPW'(exponent), quotient[WIDTH-1:0]};
  endfunction

  function automatic logic [ENTRY_COUNT_W-1:0] host_n(input logic [31:0] t);
    logic [90:0] scaled;
    scaled = 91'(t + 32'd6553600) * 91'(N_FACTOR) + {15'b0, {76{1'b1}}};
    return ENTRY_COUNT_W'(scaled[90:76]) + ENTRY_COUNT_W'(10);
  endfunction

  function automatic logic normalized(input logic [MPW-1:0] word);
    // Only finite, nonzero encodings use the mantissa.
    return word[MPW-1] || word[MPW-2] || word[WIDTH-1];
  endfunction

  logic start_ready, start_valid, accepted;
  logic entry_ready, entry_valid, bern_ready, bern_valid, out_valid, ovf, unf;
  logic [31:0] sigma_input, t_input;
  logic [63:0] a, b, denominator;
  logic [MPW-1:0] sigma_mpf, t_mpf, inv_re, inv_im, inv_np2;
  logic [MPW-1:0] z_re, z_im, bern_data;
  logic [ENTRY_COUNT_W-1:0] n_input, n_latched, entry_count, entry_index;
  logic [BERN_COUNT_W-1:0] bern_count;
  logic [95:0] lnn_fx;
  logic [135:0] lnn2pi;
  logic pending, result_matches_pending;
  logic below_eps;
  logic [31:0] sigma_latched, sigma_delta_raw;
  // Sign box bookkeeping: requests issued, results received, the six results.
  logic [2:0] box_requests, box_results;
  logic [MPW-1:0] box_re [0:BOX_REQUESTS-1];
  logic [MPW-1:0] box_im [0:BOX_REQUESTS-1];
  logic box_configured, box_result_matches, box_done;
  logic opposite_t_lo, opposite_t_hi, opposite_mid;
  logic offline_can_start;
  // RH path bookkeeping: the point the path is on, whether the next request
  // is the probe one sigma step to the right, and how the path ended.
  logic [31:0] path_sigma, path_t;
  logic path_configured, path_probe, path_can_start;
  logic path_done, path_lost, path_converged;
  logic [4:0] path_moves;

  assign start_valid = rst_n && start_ready && box_configured && offline_can_start &&
                       path_can_start &&
                       (!BOX_MODE || box_requests < 3'(BOX_REQUESTS)) &&
                       (!SYMBOLIC_BOX || !pending || (out_valid && box_result_matches));
  assign accepted = start_valid && start_ready;

  a_legal_q16: assume property (@(posedge clk) disable iff (!rst_n)
      !SYMBOLIC_BOX && !RH_PATH && accepted |->
          (sigma_raw > 32'd0 && sigma_raw < 32'd65536 && !t_raw[31]));
  a_input_box: assume property (@(posedge clk) disable iff (!rst_n)
      !SYMBOLIC_BOX && !RH_PATH && accepted |->
          (sigma_raw >= SIGMA_LO && sigma_raw <= SIGMA_HI && t_raw >= T_LO && t_raw <= T_HI));

  // Assume 1, the functional equation. It gives
  //   |zeta(1 - sigma + i*t)| <= |zeta(sigma + i*t)|  for sigma < 1/2,
  // from a height on (Spira proved it from t = 10; later papers lower the
  // height, which is not needed here because the first zero is at t = 14.13).
  // So a small result on the left has a result at least as small at its
  // mirror point on the right, and the mirror of a grid point is a grid
  // point. With this assumption ap_small_implies_near_half is checked on
  // sigma >= 1/2 only, and on both halves below t = 10. It is a statement
  // about exact zeta taken from the literature: nothing here proves it, and
  // the RTL obeys it only up to its own error.
  if (ASSUME_SYMMETRY) begin : symmetry
    localparam logic [31:0] SYMMETRY_T_MIN = 32'h000a_0000;
    if (BOX_MODE || CERTIFY_OFFLINE || RH_PATH) begin : symmetry_misuse
      $error("ZETA_ASSUME_SYMMETRY applies to point and window runs only");
    end
    if (SIGMA_HI < SIGMA_HALF && T_LO >= SYMMETRY_T_MIN) begin : symmetry_empty
      $error("ZETA_ASSUME_SYMMETRY excludes the whole input box: it lies left of the line at t >= 10");
    end
    a_symmetry_functional_equation: assume property (@(posedge clk) disable iff (!rst_n)
        accepted |-> sigma_input >= SIGMA_HALF || t_input < SYMMETRY_T_MIN);
  end

  // Assume 2, horizontal monotonicity of xi at the harness heights.
  // xi(s) = G(s) zeta(s), G(s) = (1/2) s (s-1) pi^(-s/2) Gamma(s/2). For every t
  // it is equivalent to RH (Sondow and Dumitrescu, Period. Math. Hungar. 60
  // (2010), Corollary 1). For |t| <= 32768 it is the Lean theorem
  // BoundedH.boundedH: |xi(sigma + i*t)| is strictly increasing in sigma on
  // sigma > 1/2 (lean_hardy/bounded_h_zeta/, built on smmercuri/zeta v1-1e5;
  // standard axioms only). That proof does not assume RH: it uses the Hadamard
  // product of xi and the kernel-checked verification that no zero below
  // height 100013 is off the line. The gamma factor grows by at most R(T) between
  // two points of one height in [1/2, 1], 10 <= t <= T:
  //   R = 1.9776 (T = 96), 3.9545 (1536), 7.9090 (24576), 8.4988 (32768),
  // upper bounds in ball arithmetic by formal/em_compositional/xi_lift_cert.py
  // (Arb, 128-bit; the bound on the gamma factor was derived for this harness,
  // it is not a literature statement). So for 1/2 < s0 < sigma < 1, t >= 10:
  //   |zeta(sigma + i*t)| > |zeta(s0 + i*t)| / R(T_HI).
  // s0 is the first column right of the sigma tolerance, 1/2 + SIGMA_EPS_RAW
  // steps. If |zeta(s0 + i*t)| >= 2^EPS_EXP, every column right of s0 at that
  // height has |zeta| > 2^EPS_EXP / R > 2^XI_CLAIM_EPS_EXP, because EPS_EXP is
  // XI_LIFT_MIN or more above XI_CLAIM_EPS_EXP and R < 2^XI_LIFT_MIN.
  // With this assumption ap_small_implies_near_half is checked, from t = 10
  // up, on sigma <= s0 only (with Assume 1, on [1/2, s0]), at 2^EPS_EXP.
  // The target 2^XI_CLAIM_EPS_EXP on omitted RTL columns is conditional
  // on a separate error bound for the retained and omitted points below.
  // A failure on s0 does not imply one at the claimed threshold: that row is
  // not decided and needs a run without this assumption. Next to a zero rho
  // the column can pass only if |zeta'(rho)| * SIGMA_EPS_RAW * 2^-16 is about
  // 2^EPS_EXP or more, so the sigma tolerance has to grow with the lift.
  // What this does not check: zero locations right of s0 (they come from the
  // zero verification behind bounded H, the same facts the property checks
  // against the RTL), and the other assertions
  // on the requests it removes. The argument is for exact zeta. With an RTL
  // error of at most e on both results it needs
  //   e <= 2^XI_CLAIM_EPS_EXP * (2^L / R - 1) / (1 + 1/R),
  // 0.75%, 0.92% and 1.02% of 2^XI_CLAIM_EPS_EXP at the cutoffs t = 96, 1536
  // and 24576 (R is within 1.2% of 2^L there) and 79% with L = 4 at the top.
  // No RTL error bound over the box is established here.
  if (ASSUME_XI_COLUMN) begin : xi_column
    localparam logic [31:0] XI_T_MIN = 32'h000a_0000;
    localparam logic [32:0] XI_SIGMA_MAX = {1'b0, SIGMA_HALF} + SIGMA_EPS_RAW;
    // Smallest L with R(T_HI) < 2^L, from the bounds above.
    localparam int XI_LIFT_MIN = (T_HI <= 32'h0060_0000) ? 1 :
                                 (T_HI <= 32'h0600_0000) ? 2 :
                                 (T_HI <= 32'h6000_0000) ? 3 : 4;
    // What the two assumptions take out of this box from t = 10 up, and
    // whether the box holds the column the removed requests are reduced to.
    localparam bit XI_PRUNES_RIGHT = {1'b0, SIGMA_HI} > XI_SIGMA_MAX;
    localparam bit XI_PRUNES_LEFT = ASSUME_SYMMETRY &&
        {2'b0, SIGMA_LO} + {1'b0, SIGMA_EPS_RAW} <= {2'b0, SIGMA_HALF};
    localparam bit XI_HAS_COLUMN = {1'b0, SIGMA_LO} <= XI_SIGMA_MAX &&
                                   XI_SIGMA_MAX <= {1'b0, SIGMA_HI};
    if (BOX_MODE || CERTIFY_OFFLINE || RH_PATH) begin : xi_misuse
      $error("ZETA_ASSUME_XI_COLUMN applies to point and window runs only");
    end
    if (`ZETA_SIGMA_TOLERANCE_DEFAULTED) begin : xi_tolerance_defaulted
      $error("ZETA_ASSUME_XI_COLUMN needs ZETA_EPS_FROM_RE_ONEHALF_EXP given: its default follows the raised ZETA_EPS_EXP and moves the column");
    end
    if (SIGMA_EPS_RAW > 33'h0_0000_7fff) begin : xi_no_column
      $error("ZETA_ASSUME_XI_COLUMN needs a sigma tolerance below one half: the column 1/2 + 2**ZETA_EPS_FROM_RE_ONEHALF_EXP is outside the strip");
    end
    if (longint'(EPS_EXP) - longint'(XI_CLAIM_EPS_EXP) < longint'(XI_LIFT_MIN)) begin : xi_lift
      $error("ZETA_ASSUME_XI_COLUMN needs ZETA_EPS_EXP >= ZETA_XI_CLAIM_EPS_EXP + %0d for heights up to ZETA_T_HI (4 covers every legal height)",
             XI_LIFT_MIN);
    end
    if (T_HI >= XI_T_MIN && (XI_PRUNES_RIGHT || XI_PRUNES_LEFT) && !XI_HAS_COLUMN) begin : xi_column_absent
      $error("ZETA_ASSUME_XI_COLUMN: from t = 10 up the assumptions remove requests of this box, and the box does not hold the column 1/2 + 2**ZETA_EPS_FROM_RE_ONEHALF_EXP they are reduced to");
    end
    a_xi_monotone_column: assume property (@(posedge clk) disable iff (!rst_n)
        accepted |-> {1'b0, sigma_input} <= XI_SIGMA_MAX || t_input < XI_T_MIN);
    if (T_HI >= XI_T_MIN && XI_HAS_COLUMN) begin : xi_column_present
      // Tag the accepted request. On a simultaneous result and next start
      // the cover samples the old tag, even if the new height is different.
      logic column_pending;
      always_ff @(posedge clk) begin
        if (!rst_n) column_pending <= 1'b0;
        else if (accepted)
          column_pending <= t_input >= XI_T_MIN && {1'b0, sigma_input} == XI_SIGMA_MAX;
        else if (out_valid) column_pending <= 1'b0;
      end
      cp_xi_column_request: cover property (@(posedge clk) disable iff (!rst_n)
          accepted && t_input >= XI_T_MIN && {1'b0, sigma_input} == XI_SIGMA_MAX);
      cp_xi_column_result: cover property (@(posedge clk) disable iff (!rst_n)
          column_pending && out_valid && result_matches_pending);
    end
  end

  // The request behind the result in flight. They change with the accepted
  // request, so at the cycle of a result they still hold its point.
  if (CEX_WITNESS) begin : cex_witness
    logic [31:0] sigma, t;
    if (BOX_MODE || CERTIFY_OFFLINE || RH_PATH) begin : witness_misuse
      $error("ZETA_CEX_WITNESS applies to point and window runs only");
    end
    always_ff @(posedge clk) begin
      if (!rst_n) begin
        sigma <= '0;
        t <= '0;
      end else if (accepted) begin
        sigma <= sigma_input;
        t <= t_input;
      end
    end
  end

  // A fixed input is a constant so that its whole cone folds at elaboration.
  if (BOX_MODE) begin : box_inputs
    logic [31:0] sigma_lo, sigma_hi, sigma_mid, t_lo, t_hi;

    if (SYMBOLIC_BOX) begin : symbolic_box
      // Per-request allowance above the Z64 controller's 55 cycles per
      // power-sum term and its fixed setup and tail latency. The extra
      // cycles include selecting the box and storing the final result.
      localparam int BOX_CYCLE_LIMIT = BOX_REQUESTS * (7000 + 60 * N_MAX);
      localparam int BOX_AGE_W = $clog2(BOX_CYCLE_LIMIT + 1);
      localparam logic [31:0] FIRST_ZERO_T_LO = 32'h000e_227d;
      logic [31:0] center_sigma, lower_t;
      logic [BOX_AGE_W-1:0] box_age;
      logic opposite_box;

      if (SIGN_BOX || HAS_EXPECT || HAS_BOX_EXPECT || ENTRY_ROWS != N_MAX + 1) begin : box_misuse
        $error("ZETA_SYMBOLIC_BOX requires the full entry table and no fixed box or golden words");
      end

      // Selection happens on the first active clock, ahead of the first DUT
      // request. Both raw inputs are free on every later clock.
      a_symbolic_box_inputs: assume property (@(posedge clk) disable iff (!rst_n)
          !box_configured |->
              sigma_raw >= 32'd2 && sigma_raw <= 32'h0000_fffe && t_raw <= 32'h7fff_fffe);

      always_ff @(posedge clk) begin
        if (!rst_n) begin
          box_configured <= 1'b0;
          center_sigma <= '0;
          lower_t <= '0;
          box_age <= '0;
        end else begin
          if (!box_configured) begin
            box_configured <= 1'b1;
            center_sigma <= sigma_raw;
            lower_t <= t_raw;
          end
          if (!box_done && box_age < BOX_AGE_W'(BOX_CYCLE_LIMIT)) begin
            box_age <= box_age + 1'b1;
          end
        end
      end

      assign sigma_lo = center_sigma - 32'd1;
      assign sigma_hi = center_sigma + 32'd1;
      assign sigma_mid = center_sigma;
      assign t_lo = lower_t;
      assign t_hi = lower_t + 32'd1;
      assign opposite_box = opposite_t_lo && opposite_t_hi && opposite_mid;

      ap_symbolic_box_request_order: assert property (@(posedge clk) disable iff (!rst_n)
          accepted |-> box_requests < 3'(BOX_REQUESTS) &&
              ((box_requests == box_results && !pending && !out_valid) ||
               (out_valid && box_result_matches)));
      ap_box_six_results: assert property (@(posedge clk) disable iff (!rst_n)
          out_valid |-> box_result_matches);
      ap_symbolic_box_completes: assert property (@(posedge clk) disable iff (!rst_n)
          !box_done |-> box_age < BOX_AGE_W'(BOX_CYCLE_LIMIT));
      ap_opposite_box_centered: assert property (@(posedge clk) disable iff (!rst_n)
          box_done && opposite_box |-> center_sigma == SIGMA_HALF);
      cp_box_done: cover property (@(posedge clk) disable iff (!rst_n)
          box_done);
      cp_first_zero_box: cover property (@(posedge clk) disable iff (!rst_n)
          box_done && opposite_box && center_sigma == SIGMA_HALF && lower_t == FIRST_ZERO_T_LO);
    end else begin : fixed_box
      if (SIGMA_FIXED || T_FIXED || HAS_EXPECT || (SIGMA_LO + SIGMA_HI) % 2 != 0) begin : box_misuse
        $error("ZETA_SIGN_BOX needs SIGMA_LO < SIGMA_HI with an even sum, T_LO < T_HI, %s",
               "and no ZETA_EXPECT_RE/IM");
      end
      assign box_configured = 1'b1;
      assign sigma_lo = SIGMA_LO;
      assign sigma_hi = SIGMA_HI;
      assign sigma_mid = SIGMA_MID;
      assign t_lo = T_LO;
      assign t_hi = T_HI;
    end

    // Requests 0-3 are the corners, 4 and 5 the middle column.
    assign sigma_input = box_requests >= 3'd4 ? sigma_mid :
                         box_requests[0] ? sigma_hi : sigma_lo;
    assign t_input = (box_requests >= 3'd4 ? box_requests[0] : box_requests[1]) ? t_hi : t_lo;
  end else if (RH_PATH) begin : path_inputs
    assign box_configured = path_configured;
    assign sigma_input = path_probe ? path_sigma + 32'd1 : path_sigma;
    assign t_input = path_t;
  end else begin : point_or_window
    assign box_configured = 1'b1;
    assign sigma_input = SIGMA_FIXED ? SIGMA_LO : sigma_raw;
    assign t_input = T_FIXED ? T_LO : t_raw;
  end
  assign n_input = host_n(t_input);

  // Under ZETA_ROM_BIND the entries array always holds the whole released
  // table (rows 0 to N_MAX), which the generated module writes with one plain
  // assign per row; ENTRY_ROWS then only bounds the request
  // (ap_rom_covers_request).
`ifdef ZETA_ROM_BIND
  localparam int ENTRY_TABLE_ROWS = N_MAX + 1;
`else
  localparam int ENTRY_TABLE_ROWS = ENTRY_ROWS;
`endif
  logic [231:0] entries [0:ENTRY_TABLE_ROWS-1];
  logic [MPW-1:0] inv_np2_table [0:N_MAX-N_MIN];
  logic [MPW-1:0] bern_table [0:BERN_ROWS-1];
  // ZETA_ROM_BIND: the modules zeta_rom_entries, zeta_rom_inv_np2 and
  // zeta_rom_bern of sim_build/zeta_formal/rom_bind.sv
  // (formal/em_compositional/rom_bind.py) drive the three tables instead.
  // JasperGold on the farm read the tables of these initial blocks as zero.
  // Of the generated forms, a bind into this (top) module had no effect, and
  // localparam arrays copied by genvar loops left the 9,081- and 9,119-row
  // tables free; the modules now write one plain assign per row (see "Tables
  // in JasperGold" in formal/em_compositional/README.md).
`ifdef ZETA_ROM_BIND
  zeta_rom_entries #(.ROWS(ENTRY_TABLE_ROWS)) u_zeta_rom_entries (.entries(entries));
  zeta_rom_inv_np2 #(.ROWS(N_MAX - N_MIN + 1), .MPW(MPW)) u_zeta_rom_inv_np2 (
      .inv_np2_table(inv_np2_table));
  zeta_rom_bern #(.ROWS(BERN_ROWS), .MPW(MPW)) u_zeta_rom_bern (.bern_table(bern_table));
`else
  initial begin
    $readmemh(`ZETA_ENTRIES_FILE, entries);
    $readmemh("sim_build/zeta_formal/inv_np2.mem", inv_np2_table);
    $readmemh("sim_build/zeta_formal/bern.mem", bern_table);
  end
`endif
  // The tables are constants whose rows are all nonzero except entries row
  // 0 (ln 1). Each assertion checks a first, a middle and a last row of one
  // table, so a table read as zero, or one cut short, fails at once by name,
  // instead of a result computed from it failing later.
  // (Nets, not the memory reads, in the assertions: yosys-slang, used by
  // sim/state_regs.py, does not accept memory reads inside an assertion.)
  if (ENTRY_TABLE_ROWS > 1) begin : tables_loaded
    localparam int INV_LAST = N_MAX - N_MIN;
    logic inv_np2_nonzero, bern_nonzero, entries_nonzero;
    assign inv_np2_nonzero = inv_np2_table[0] != '0 && inv_np2_table[INV_LAST / 2] != '0 &&
                             inv_np2_table[INV_LAST] != '0;
    assign bern_nonzero = bern_table[0] != '0 && bern_table[BERN_ROWS / 2] != '0 &&
                          bern_table[BERN_ROWS - 1] != '0;
    assign entries_nonzero = entries[1] != '0 && entries[ENTRY_TABLE_ROWS / 2] != '0 &&
                             entries[ENTRY_TABLE_ROWS - 1] != '0;
    ap_inv_np2_loaded: assert property (@(posedge clk) disable iff (!rst_n) inv_np2_nonzero);
    ap_bern_loaded: assert property (@(posedge clk) disable iff (!rst_n) bern_nonzero);
    ap_entries_loaded: assert property (@(posedge clk) disable iff (!rst_n) entries_nonzero);
  end
  assign {lnn_fx, lnn2pi} = entries[entry_index];

  // 1/(s-1) = (-a - i*b) * 2^16 / (a*a + b*b), in raw Q16.16 units.
  assign a = 64'd65536 - 64'(sigma_input);
  assign b = 64'(t_input);
  assign denominator = a * a + b * b;
  assign inv_re = negative_ratio_mpf(a << 16, denominator);
  assign inv_im = negative_ratio_mpf(b << 16, denominator);
  assign inv_np2 = inv_np2_table[n_input - ENTRY_COUNT_W'(N_MIN)];
  assign sigma_mpf = fixed_to_mpf(sigma_input);
  assign t_mpf = fixed_to_mpf(t_input);

  // Feed ln(1)..ln(N+1), repeat ln(N+1), and supply M Bernoulli beats.
  // The two streams advance independently on valid/ready handshakes.
  assign entry_valid = pending && entry_count < n_latched + ENTRY_COUNT_W'(2);
  assign entry_index = entry_count > n_latched ? n_latched : entry_count;
  assign bern_valid = pending && bern_count < BERN_COUNT_W'(M);
  assign bern_data = bern_valid ? bern_table[bern_count] : '0;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      pending       <= 1'b0;
      sigma_latched <= '0;
      n_latched     <= '0;
      entry_count   <= '0;
      bern_count    <= '0;
    end else if (accepted) begin
      pending       <= 1'b1;
      sigma_latched <= sigma_input;
      n_latched     <= n_input;
      entry_count   <= '0;
      bern_count    <= '0;
    end else begin
      if (out_valid) pending <= 1'b0;
      if (entry_valid && entry_ready) entry_count <= entry_count + 1'b1;
      if (bern_valid && bern_ready) bern_count <= bern_count + 1'b1;
    end
  end

`ifdef ZETA_PATH_ORACLE
  if (!RH_PATH) begin : oracle_misuse
    $error("ZETA_PATH_ORACLE needs ZETA_RH_PATH=1");
  end
  // Stage 3 of the RH path proof: the listed words instead of the datapath.
  // The instance keeps the name dut; nothing below looks inside it.
  zeta_path_oracle dut (
      .clk, .rst_n, .start_valid, .start_ready,
      .sigma_in(sigma_input), .t_in(t_input),
      .entry_ready, .bern_ready, .streams_done(result_matches_pending),
      .cfg_open(!path_configured),
      .cfg_sigma(SIGMA_FIXED ? SIGMA_LO : sigma_raw), .cfg_t(T_FIXED ? T_LO : t_raw),
      .out_valid, .z_re, .z_im, .ovf, .unf
  );
`else
  euler_maclaurin_top #(
      .LIMBS(1), .EXPW(EXPW), .PHW(96), .FG(88), .CONSTW(96),
      .TERMS(22), .CTERMS(11),
      .EXP_ROM("rtl/common/fn/tables/expln_w64_exp.mem"),
      .CEXP_ROM("rtl/common/fn/tables/cexp_w64.mem")
  ) dut (
      .clk, .rst_n, .start_valid, .start_ready, .ps_only(1'b0),
      .sigma(sigma_mpf), .t_mpf, .t_fx({16'b0, t_input, 16'b0}),
      .n_in(24'(n_input)), .m_in(12'(M)),
      .inv_sm1_re(inv_re), .inv_sm1_im(inv_im), .inv_np2,
      .entry_valid, .entry_ready, .entry_lnn_fx(lnn_fx), .entry_lnn2pi(lnn2pi),
      .bern_valid, .bern_ready, .bern_data,
      .out_valid, .z_re, .z_im, .ovf, .unf
  );
`endif

  zeta_mpf_magnitude #(.WIDTH(WIDTH), .EXPW(EXPW), .EPS_EXP(EPS_EXP)) magnitude (
      .z_re, .z_im, .below_eps
  );

  assign sigma_delta_raw = (sigma_latched >= SIGMA_HALF) ?
                           sigma_latched - SIGMA_HALF : SIGMA_HALF - sigma_latched;

  // SVA samples the previous transaction's tag even if a new start coincides
  // with out_valid. The nonblocking updates then save the next request's tag.
  // The driver requests again in the cycle a result arrives, so pending stays
  // set after the first request. The completed stream counts are what tie a
  // result to the request whose tag is sampled here.
  assign result_matches_pending = pending && entry_count == n_latched + ENTRY_COUNT_W'(2) &&
                                  bern_count == BERN_COUNT_W'(M);
  ap_result_has_request: assert property (@(posedge clk) disable iff (!rst_n)
      out_valid |-> result_matches_pending);
  // A point/window stream from reset must launch whenever idle and return
  // each result before replacing its tag. The new request can share the
  // completion edge. One-request snapshots start after acceptance and use
  // their own pinned state and result cover, without this extra register.
  if (!BOX_MODE && !CERTIFY_OFFLINE && !RH_PATH && !`ZETA_ONE_REQUEST) begin : request_progress
    // The full-mode latency is 98 + 55*N + 130*M. Allow some slack and use
    // the largest legal N in this window. Age is zero on the first cycle
    // after acceptance and saturates if a result never arrives.
    localparam int CYCLE_LIMIT = 500 + 60 * int'(host_n(T_HI)) + 130 * M;
    localparam int AGE_W = $clog2(CYCLE_LIMIT + 1);
    logic [AGE_W-1:0] age;

    always_ff @(posedge clk) begin
      if (!rst_n || !pending || (out_valid && result_matches_pending)) age <= '0;
      else if (age < AGE_W'(CYCLE_LIMIT)) age <= age + 1'b1;
    end
    ap_request_ready: assert property (@(posedge clk) disable iff (!rst_n)
        !pending |-> accepted);
    ap_request_order: assert property (@(posedge clk) disable iff (!rst_n)
        pending && accepted |-> out_valid && result_matches_pending);
    ap_request_completes: assert property (@(posedge clk) disable iff (!rst_n)
        pending |-> age < AGE_W'(CYCLE_LIMIT));
  end
  if (!SYMBOLIC_BOX && !CERTIFY_OFFLINE && !RH_PATH) begin : small_result
    ap_small_implies_near_half: assert property (@(posedge clk) disable iff (!rst_n)
        out_valid && below_eps |-> {1'b0, sigma_delta_raw} < SIGMA_EPS_RAW);
    cp_small_result: cover property (@(posedge clk) disable iff (!rst_n)
        out_valid && below_eps);
  end
  // The ln(n) ROM supplies rows 0..N, and inv_np2 is indexed by N - N_MIN.
  ap_rom_covers_request: assert property (@(posedge clk) disable iff (!rst_n)
      accepted |-> int'(n_input) >= N_MIN && int'(n_input) <= N_MAX &&
                    int'(n_input) < ENTRY_ROWS);
  // Check the sticky overflow and underflow indicators for the whole request.
  ap_flags_clear: assert property (@(posedge clk) disable iff (!rst_n)
      out_valid |-> !ovf && !unf);
  // The magnitude equivalence check in ../mag assumes normalized finite,
  // nonzero operands.
  ap_result_normalized: assert property (@(posedge clk) disable iff (!rst_n)
      out_valid |-> normalized(z_re) && normalized(z_im));

  if (HAS_EXPECT) begin : golden
    // Compare the packed output with host/zetafpga/golden/zeta_em.py.
    ap_matches_golden: assert property (@(posedge clk) disable iff (!rst_n)
        out_valid |-> z_re == EXPECT_RE && z_im == EXPECT_IM);
  end

  function automatic logic finite_normal_mpf(input logic [MPW-1:0] word);
    return !word[SPECIAL_BIT] && !word[ZERO_BIT] && word[WIDTH-1];
  endfunction

  // For normalized nonzero words, bias the signed exponent for unsigned
  // lexicographic order, then compare mantissas at the same exponent.
  function automatic logic [WIDTH+EXPW-1:0] magnitude_key(input logic [MPW-1:0] word);
    return {~word[WIDTH+EXPW-1], word[WIDTH+EXPW-2:0]};
  endfunction

  if (CERTIFY_OFFLINE) begin : offline_certificate
    // The upper height bounds N throughout the tile. Allow extra cycles
    // over the controller's fixed overhead and 55 cycles per sum term.
    localparam int CYCLE_LIMIT = 7000 + 60 * int'(host_n(T_HI));
    localparam int AGE_W = $clog2(CYCLE_LIMIT + 1);

    if (BOX_MODE || HAS_EXPECT || HAS_BOX_EXPECT || ENTRY_ROWS != N_MAX + 1) begin : incompatible_modes
      $error("ZETA_CERTIFY_OFFLINE requires the full entry table and no sign box or golden words");
    end
    if (!CERT_ON_LINE && (SIGMA_LO < 32'd1 || SIGMA_HI > 32'd65535 || SIGMA_LO > SIGMA_HI ||
        !(SIGMA_HI < SIGMA_HALF || SIGMA_LO > SIGMA_HALF) || T_LO > T_HI || T_HI[31])) begin : invalid_tile
      $error("ZETA_CERTIFY_OFFLINE requires a legal Q16.16 tile strictly on one side of sigma=0.5");
    end
    if (CERT_ON_LINE && (SIGMA_LO != SIGMA_HALF || SIGMA_HI != SIGMA_HALF ||
        T_LO > T_HI || T_HI[31])) begin : invalid_line_tile
      $error("ZETA_CERT_ON_LINE requires sigma = 0.5 exactly (ZETA_SIGMA_LO = ZETA_SIGMA_HI = 32'h00008000)");
    end
    if ((CERT_COMPONENT != 0 && CERT_COMPONENT != 1) ||
        (CERT_NEGATIVE != 0 && CERT_NEGATIVE != 1)) begin : invalid_projection
      $error("ZETA_CERT_COMPONENT and ZETA_CERT_NEGATIVE must be zero or one");
    end
    if (!finite_normal_mpf(CERT_RTL_LO) || CERT_RTL_LO[SIGN_BIT] ||
        !finite_normal_mpf(CERT_RTL_HI) || CERT_RTL_HI[SIGN_BIT] ||
        !finite_normal_mpf(CERT_ERROR) || CERT_ERROR[SIGN_BIT] ||
        magnitude_key(CERT_RTL_LO) > magnitude_key(CERT_RTL_HI)) begin : invalid_certificate
      $error("Offline certificate requires positive normalized MPF values and ordered RTL bounds");
    end

    logic launched, completed, result_for_request;
    logic [AGE_W-1:0] age;
    logic [MPW-1:0] component_word;
    logic [WIDTH+EXPW-1:0] component_magnitude;

    assign offline_can_start = !launched;
    assign result_for_request = launched && !completed && result_matches_pending;
    assign component_word = CERT_COMPONENT == 0 ? z_re : z_im;
    assign component_magnitude = magnitude_key(component_word);

    always_ff @(posedge clk) begin
      if (!rst_n) begin
        launched <= 1'b0;
        completed <= 1'b0;
        age <= '0;
      end else begin
        if (accepted) launched <= 1'b1;
        if (out_valid && result_for_request) completed <= 1'b1;
        if (!completed && age < AGE_W'(CYCLE_LIMIT)) age <= age + 1'b1;
      end
    end

    ap_offline_request_legal: assert property (@(posedge clk) disable iff (!rst_n)
        accepted |-> !launched && (CERT_ON_LINE ? sigma_input == SIGMA_HALF : sigma_input != SIGMA_HALF) &&
            sigma_input >= SIGMA_LO && sigma_input <= SIGMA_HI &&
            t_input >= T_LO && t_input <= T_HI);
    ap_offline_single_result: assert property (@(posedge clk) disable iff (!rst_n)
        out_valid |-> result_for_request);
    // Count from reset release so a missing launch also violates completion.
    ap_offline_completes: assert property (@(posedge clk) disable iff (!rst_n)
        !completed |-> age < AGE_W'(CYCLE_LIMIT));
    ap_offline_rtl_enclosure: assert property (@(posedge clk) disable iff (!rst_n)
        out_valid |-> finite_normal_mpf(component_word) &&
            component_word[SIGN_BIT] == (CERT_NEGATIVE == 1) &&
            component_magnitude >= magnitude_key(CERT_RTL_LO) &&
            component_magnitude <= magnitude_key(CERT_RTL_HI));
    ap_offline_excludes_zero: assert property (@(posedge clk) disable iff (!rst_n)
        out_valid |-> finite_normal_mpf(component_word) &&
            component_magnitude > magnitude_key(CERT_ERROR));
    cp_offline_result: cover property (@(posedge clk) disable iff (!rst_n)
        out_valid && result_for_request);
  end else if (`ZETA_ONE_REQUEST) begin : one_request
    // One request, then quiet: the proof ends with the first result.
    logic launched;
    if (SIGN_BOX || SYMBOLIC_BOX || `ZETA_RH_PATH) begin : one_request_modes
      $error("ZETA_ONE_REQUEST applies to point and window runs only");
    end
    always_ff @(posedge clk) begin
      if (!rst_n) begin
        launched <= 1'b0;
      end else if (accepted) begin
        launched <= 1'b1;
      end
    end
    assign offline_can_start = !launched;
    cp_one_request_done: cover property (@(posedge clk) disable iff (!rst_n)
        launched && out_valid);
  end else begin : no_offline_request_limit
    assign offline_can_start = 1'b1;
  end

  // ---- sign box ------------------------------------------------------------
  function automatic logic word_is_zero(input logic [MPW-1:0] word);
    return word[ZERO_BIT] || word[WIDTH-1:0] == '0;
  endfunction

  function automatic int word_exponent(input logic [MPW-1:0] word);
    return int'($signed(word[WIDTH+:EXPW]));
  endfunction

  // Re(a * conj(b)) = a_re*b_re + a_im*b_im < 0, exactly, for finite words.
  // A word is (-1)^sign * mantissa * 2^(exponent - WIDTH); the two products
  // are compared on a common scale, so no normalization is assumed.
  function automatic logic points_opposite(
      input logic [MPW-1:0] a_re, a_im, b_re, b_im
  );
    logic zero_re, zero_im, neg_re, neg_im, re_larger;
    logic [2*WIDTH-1:0] mag_re, mag_im;
    logic [4*WIDTH-1:0] scaled_re, scaled_im;
    int shift;
    if (a_re[SPECIAL_BIT] || a_im[SPECIAL_BIT] || b_re[SPECIAL_BIT] || b_im[SPECIAL_BIT])
      return 1'b0;
    zero_re = word_is_zero(a_re) || word_is_zero(b_re);
    zero_im = word_is_zero(a_im) || word_is_zero(b_im);
    neg_re = a_re[SIGN_BIT] ^ b_re[SIGN_BIT];
    neg_im = a_im[SIGN_BIT] ^ b_im[SIGN_BIT];
    if (zero_re && zero_im) return 1'b0;
    if (zero_re) return neg_im;
    if (zero_im) return neg_re;
    if (neg_re == neg_im) return neg_re;
    // Opposite signs: the sum is negative when the negative product is larger.
    mag_re = (2*WIDTH)'(a_re[WIDTH-1:0]) * (2*WIDTH)'(b_re[WIDTH-1:0]);
    mag_im = (2*WIDTH)'(a_im[WIDTH-1:0]) * (2*WIDTH)'(b_im[WIDTH-1:0]);
    shift = word_exponent(a_re) + word_exponent(b_re) - word_exponent(a_im) - word_exponent(b_im);
    if (shift >= 2*WIDTH) begin
      re_larger = 1'b1;  // mag_re >= 1 and mag_im < 2^(2*WIDTH)
    end else if (shift <= -2*WIDTH) begin
      re_larger = 1'b0;
    end else begin
      scaled_re = (4*WIDTH)'(mag_re) << (shift > 0 ? shift : 0);
      scaled_im = (4*WIDTH)'(mag_im) << (shift < 0 ? -shift : 0);
      if (scaled_re == scaled_im) return 1'b0;  // the sum is exactly zero
      re_larger = scaled_re > scaled_im;
    end
    return neg_re ? re_larger : !re_larger;
  endfunction

  assign box_result_matches = box_results < 3'(BOX_REQUESTS) &&
      (!SYMBOLIC_BOX || (box_requests == box_results + 3'd1 && result_matches_pending));

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      box_requests <= '0;
      box_results  <= '0;
      box_done     <= 1'b0;
    end else if (BOX_MODE) begin
      if (accepted) box_requests <= box_requests + 3'd1;
      if (out_valid && box_result_matches) begin
        box_re[box_results] <= z_re;
        box_im[box_results] <= z_im;
        box_results <= box_results + 3'd1;
        if (box_results == 3'(BOX_REQUESTS - 1)) box_done <= 1'b1;
      end
    end
  end

  assign opposite_t_lo = points_opposite(box_re[0], box_im[0], box_re[1], box_im[1]);
  assign opposite_t_hi = points_opposite(box_re[2], box_im[2], box_re[3], box_im[3]);
  assign opposite_mid  = points_opposite(box_re[4], box_im[4], box_re[5], box_im[5]);

  if (SIGN_BOX) begin : sign_box
    // Negative dot products between SIGMA_LO and SIGMA_HI on both rows.
    ap_opposite_across_sigma: assert property (@(posedge clk) disable iff (!rst_n)
        box_done |-> opposite_t_lo && opposite_t_hi);
    // A negative dot product between T_LO and T_HI on the middle column.
    ap_opposite_across_t: assert property (@(posedge clk) disable iff (!rst_n)
        box_done |-> opposite_mid);
    // The driver stops after the sixth request.
    ap_box_six_results: assert property (@(posedge clk) disable iff (!rst_n)
        out_valid |-> box_results < 3'(BOX_REQUESTS));
    if (HAS_BOX_EXPECT) begin : box_golden
      ap_box_matches_golden: assert property (@(posedge clk) disable iff (!rst_n)
          out_valid && box_results < 3'(BOX_REQUESTS) |->
              z_re == BOX_EXPECT_RE[MPW*box_results +: MPW] &&
              z_im == BOX_EXPECT_IM[MPW*box_results +: MPW]);
    end
    cp_box_done: cover property (@(posedge clk) disable iff (!rst_n)
        box_done);
  end

  // ---- RH path -------------------------------------------------------------
  // A start point that is a counterexample of ap_small_implies_near_half sits
  // in a small disc around a zero. Near a zero zeta(s) ~ zeta'(rho) * (s - rho),
  // so s - zeta(s)/zeta'(s) points at the zero from anywhere in the disc. With
  // f = zeta(s) and g = zeta(s + one sigma step), g - f stands in for
  // zeta' times the step, and the move in raw Q16.16 steps is f / (g - f):
  //   (dx, dt) = round(f * conj(g - f) / |g - f|^2),  next = (sigma - dx, t - dt).
  // The path stops where the move is zero (converged), on an exact zero result,
  // or after PATH_STEPS moves, on the point it has reached: the candidate. It
  // is lost when a result is too large for the fixed-point window below, the
  // slope vanishes, a move exceeds the limit for its height, or it leaves the
  // legal domain. This is a heuristic, not a proof step: f and g are truncated
  // to 2^-PATH_FRAC and the slope is a one-step difference.
  localparam int PATH_FRAC = 40;
  localparam int PATH_W = 32;

  // The largest trusted move: a quarter of the mean zero spacing,
  // 65536 * (pi/2) / ln(t / (2*pi)) raw steps at the upper height of the band
  // t is in, so it shrinks as t grows. Below t = 16 the value at 16 is used.
  function automatic logic [31:0] path_step_limit(input logic [31:0] t);
    if (t[30:16] < 15'd16) return 32'd110134;
    if (t[30:16] < 15'd32) return 32'd63239;
    if (t[30:16] < 15'd64) return 32'd44353;
    if (t[30:16] < 15'd128) return 32'd34153;
    if (t[30:16] < 15'd256) return 32'd27768;
    if (t[30:16] < 15'd512) return 32'd23394;
    if (t[30:16] < 15'd1024) return 32'd20210;
    if (t[30:16] < 15'd2048) return 32'd17790;
    if (t[30:16] < 15'd4096) return 32'd15887;
    if (t[30:16] < 15'd8192) return 32'd14351;
    if (t[30:16] < 15'd16384) return 32'd13087;
    return 32'd12027;
  endfunction

  // {in range, signed value in units of 2^-PATH_FRAC}. A word is in range when
  // it is finite and below 2^(PATH_W-1-PATH_FRAC) in magnitude; lower bits
  // are truncated.
  function automatic logic [PATH_W:0] path_fx(input logic [MPW-1:0] word);
    int shift;
    logic [WIDTH-1:0] magnitude;
    logic signed [PATH_W-1:0] value;
    if (word[SPECIAL_BIT]) return {1'b0, PATH_W'(0)};
    if (word[ZERO_BIT] || word[WIDTH-1:0] == '0) return {1'b1, PATH_W'(0)};
    if (int'($signed(word[WIDTH+:EXPW])) > PATH_W - 1 - PATH_FRAC) return {1'b0, PATH_W'(0)};
    shift = WIDTH - PATH_FRAC - int'($signed(word[WIDTH+:EXPW]));
    magnitude = shift >= WIDTH ? '0 : word[WIDTH-1:0] >> shift;
    value = PATH_W'(magnitude);
    return {1'b1, word[SIGN_BIT] ? -value : value};
  endfunction

  if (RH_PATH) begin : rh_path
    // Two requests per step and one for the final point. The allowance per
    // request follows the highest height the path can reach: PATH_STEPS moves
    // of at most the largest step limit above the box (N grows with t).
    localparam int PATH_REACH = PATH_STEPS * 110134;
    localparam logic [31:0] PATH_T_TOP =
        (T_HI > 32'h7fff_ffff - 32'(PATH_REACH)) ? 32'h7fff_ffff : T_HI + 32'(PATH_REACH);
    localparam int PATH_CYCLE_LIMIT =
        (2 * PATH_STEPS + 2) * (500 + 130 * M + 60 * int'(host_n(PATH_T_TOP)));
    localparam int PATH_AGE_W = $clog2(PATH_CYCLE_LIMIT + 1);
    localparam int QW = 2 * PATH_W + 8;
    localparam logic signed [QW-1:0] Q_ZERO = '0;
    localparam logic signed [QW-1:0] Q_ONE = QW'(1);

    if (BOX_MODE || CERTIFY_OFFLINE || HAS_EXPECT || HAS_BOX_EXPECT ||
        ENTRY_ROWS != N_MAX + 1) begin : path_misuse
      $error("ZETA_RH_PATH requires the full entry table and no box, certificate or golden words");
    end
    if (SIGMA_LO < 32'd1 || SIGMA_HI > 32'h0000_fffe || SIGMA_LO > SIGMA_HI ||
        T_LO > T_HI || T_HI[31]) begin : path_invalid_box
      $error("ZETA_RH_PATH needs 1 <= SIGMA_LO <= SIGMA_HI <= 0xfffe and 0 <= T_LO <= T_HI < 2^31");
    end
    if (PATH_STEPS < 1 || PATH_STEPS > 16) begin : path_invalid_steps
      $error("ZETA_PATH_STEPS must be between 1 and 16");
    end
    if (EPS_EXP > PATH_W - 2 - PATH_FRAC) begin : path_invalid_eps
      $error("ZETA_RH_PATH needs ZETA_EPS_EXP <= -10, the fixed-point window of the path");
    end

    logic [PATH_AGE_W-1:0] path_age;
    logic path_first, start_small;
    logic [31:0] start_sigma, start_delta, path_delta;
    logic signed [PATH_W-1:0] f_re, f_im, z_fx_re, z_fx_im;
    logic z_ok_re, z_ok_im, z_ok;
    logic signed [PATH_W:0] d_re, d_im;
    logic signed [QW-1:0] num_re, num_im, den, den2, q_re, q_im, limit;
    logic signed [33:0] next_sigma, next_t;
    logic [2*PATH_W-1:0] start_mag2, cand_mag2, z_mag2;
    logic step_zero, step_bad, start_cex;
    // The last accepted request, kept apart from the driver's own signals.
    logic req_seen, req_probe;
    logic [31:0] req_sigma, req_t;
    logic [5:0] req_count;

    assign {z_ok_re, z_fx_re} = path_fx(z_re);
    assign {z_ok_im, z_fx_im} = path_fx(z_im);
    assign z_ok = z_ok_re && z_ok_im;
    assign z_mag2 = (2*PATH_W)'(z_fx_re * z_fx_re) + (2*PATH_W)'(z_fx_im * z_fx_im);

    // On the probe result z is g. q = f * conj(d) / |d|^2 with d = g - f,
    // rounded to nearest, halves away from zero.
    assign d_re = z_fx_re - f_re;
    assign d_im = z_fx_im - f_im;
    assign num_re = QW'(f_re) * QW'(d_re) + QW'(f_im) * QW'(d_im);
    assign num_im = QW'(f_im) * QW'(d_re) - QW'(f_re) * QW'(d_im);
    assign den = QW'(d_re) * QW'(d_re) + QW'(d_im) * QW'(d_im);
    // Every operand is signed, so the division truncates toward zero; the
    // divisor is forced to one where the slope vanishes (step_bad covers it).
    assign den2 = den == Q_ZERO ? Q_ONE : den <<< 1;
    assign q_re = ((num_re <<< 1) + (num_re < Q_ZERO ? -den : den)) / den2;
    assign q_im = ((num_im <<< 1) + (num_im < Q_ZERO ? -den : den)) / den2;
    assign limit = QW'(path_step_limit(path_t));
    assign next_sigma = 34'(path_sigma) - 34'(q_re);
    assign next_t = 34'(path_t) - 34'(q_im);
    assign step_zero = q_re == Q_ZERO && q_im == Q_ZERO;
    assign step_bad = !z_ok || den == Q_ZERO ||
                      q_re > limit || q_re < -limit || q_im > limit || q_im < -limit ||
                      next_sigma < 34'sd1 || next_sigma > 34'sd65534 ||
                      next_t < 34'sd0 || next_t > 34'sh0_7fff_ffff;

    assign path_can_start = path_configured && !path_done && !path_lost && !pending;

    // The start point is free in the box on the first active clock only.
    a_path_start: assume property (@(posedge clk) disable iff (!rst_n)
        !path_configured |->
            sigma_raw >= SIGMA_LO && sigma_raw <= SIGMA_HI && t_raw >= T_LO && t_raw <= T_HI);

    always_ff @(posedge clk) begin
      if (!rst_n) begin
        path_configured <= 1'b0;
        path_sigma <= '0;
        path_t <= '0;
        path_probe <= 1'b0;
        path_moves <= '0;
        path_done <= 1'b0;
        path_lost <= 1'b0;
        path_converged <= 1'b0;
        path_first <= 1'b1;
        start_small <= 1'b0;
        start_sigma <= '0;
        start_mag2 <= '0;
        cand_mag2 <= '0;
        f_re <= '0;
        f_im <= '0;
        path_age <= '0;
        req_seen <= 1'b0;
        req_probe <= 1'b0;
        req_sigma <= '0;
        req_t <= '0;
        req_count <= '0;
      end else begin
        if (accepted) begin
          req_seen <= 1'b1;
          req_probe <= path_probe;
          req_sigma <= sigma_input;
          req_t <= t_input;
          req_count <= req_count + 6'd1;
        end
        if (!path_configured) begin
          path_configured <= 1'b1;
          path_sigma <= SIGMA_FIXED ? SIGMA_LO : sigma_raw;
          path_t <= T_FIXED ? T_LO : t_raw;
          start_sigma <= SIGMA_FIXED ? SIGMA_LO : sigma_raw;
        end
        if (!path_done && !path_lost && path_age < PATH_AGE_W'(PATH_CYCLE_LIMIT)) begin
          path_age <= path_age + 1'b1;
        end
        if (out_valid && pending && !path_done && !path_lost) begin
          if (!path_probe) begin
            // The result at the point the path is on.
            path_first <= 1'b0;
            if (path_first) begin
              start_small <= below_eps;
              start_mag2 <= z_mag2;
            end
            if (!z_ok) begin
              path_lost <= 1'b1;
            end else begin
              f_re <= z_fx_re;
              f_im <= z_fx_im;
              cand_mag2 <= z_mag2;
              if (z_fx_re == 0 && z_fx_im == 0) begin
                path_done <= 1'b1;
                path_converged <= 1'b1;
              end else if (path_moves == 5'(PATH_STEPS)) begin
                path_done <= 1'b1;
              end else begin
                path_probe <= 1'b1;
              end
            end
          end else begin
            // The probe result: move, or stop where the move is zero.
            if (step_bad) begin
              path_lost <= 1'b1;
            end else if (step_zero) begin
              path_done <= 1'b1;
              path_converged <= 1'b1;
            end else begin
              path_sigma <= next_sigma[31:0];
              path_t <= next_t[31:0];
              path_moves <= path_moves + 5'd1;
              path_probe <= 1'b0;
            end
          end
        end
      end
    end

    assign start_delta = start_sigma >= SIGMA_HALF ? start_sigma - SIGMA_HALF
                                                   : SIGMA_HALF - start_sigma;
    assign path_delta = path_sigma >= SIGMA_HALF ? path_sigma - SIGMA_HALF
                                                 : SIGMA_HALF - path_sigma;
    // The start is a counterexample of ap_small_implies_near_half.
    assign start_cex = !path_first && start_small && {1'b0, start_delta} >= SIGMA_EPS_RAW;

    // Every counterexample in the start set leads to a candidate on the line
    // (within the same sigma tolerance as ap_small_implies_near_half).
    ap_path_ends_on_line: assert property (@(posedge clk) disable iff (!rst_n)
        path_done && start_cex |-> {1'b0, path_delta} < SIGMA_EPS_RAW);
    // The heuristic does not give up on a counterexample.
    ap_path_not_lost: assert property (@(posedge clk) disable iff (!rst_n)
        start_cex |-> !path_lost);
    // A path that moved ends on a smaller result than it started on.
    ap_path_descends: assert property (@(posedge clk) disable iff (!rst_n)
        path_done && path_moves != '0 |-> cand_mag2 < start_mag2);
    if (HAS_PATH_CANDIDATE) begin : one_candidate
      // The whole start set points at one candidate.
      ap_path_one_candidate: assert property (@(posedge clk) disable iff (!rst_n)
          path_done && start_cex |-> path_sigma == SIGMA_HALF && path_t == PATH_CANDIDATE_T);
    end
    // Against the last accepted request: a probe follows a point request and
    // is one sigma step to its right at the same height, a point request
    // follows a probe (or is the first, or the last one after PATH_STEPS
    // moves), and there are at most 2 * PATH_STEPS + 1 requests.
    ap_path_request_order: assert property (@(posedge clk) disable iff (!rst_n)
        accepted |-> !pending && int'(req_count) < 2 * PATH_STEPS + 1 &&
            (path_probe ? req_seen && !req_probe &&
                          sigma_input == req_sigma + 32'd1 && t_input == req_t
                        : !req_seen || req_probe));
    ap_path_completes: assert property (@(posedge clk) disable iff (!rst_n)
        !path_done && !path_lost |-> path_age < PATH_AGE_W'(PATH_CYCLE_LIMIT));

    cp_path_start_cex: cover property (@(posedge clk) disable iff (!rst_n)
        start_cex);
    cp_path_done: cover property (@(posedge clk) disable iff (!rst_n)
        path_done);
    cp_path_converged: cover property (@(posedge clk) disable iff (!rst_n)
        path_done && path_converged);
    cp_path_moved: cover property (@(posedge clk) disable iff (!rst_n)
        path_done && path_moves != '0);
    cp_path_cex_on_line: cover property (@(posedge clk) disable iff (!rst_n)
        path_done && start_cex && path_sigma == SIGMA_HALF);
    cp_path_lost: cover property (@(posedge clk) disable iff (!rst_n)
        path_lost);
  end else begin : no_rh_path
    assign path_can_start = 1'b1;
    assign path_configured = 1'b1;
    assign path_probe = 1'b0;
    assign path_done = 1'b0;
    assign path_lost = 1'b0;
    assign path_converged = 1'b0;
    assign path_moves = '0;
    assign path_sigma = '0;
    assign path_t = '0;
  end

  cp_result: cover property (@(posedge clk) disable iff (!rst_n)
      out_valid);
endmodule
