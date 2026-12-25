// RTL analyzed by every job of the compositional suite (run.tcl kinds ctrl,
// unit_*, mag, e2e, gram, limb_mul, exp_mpf, dataflow). Paths are relative to the
// repository root; start JasperGold there:
//
//   analyze -sv12 -f formal/em_compositional/jg.f <job harness files>
//
// The job harness files are not listed here on purpose: some of them bind
// checkers into RTL modules (ctrl/em_ctrl_top.sv and dataflow/em_dataflow.sv into
// euler_maclaurin_top, arith/exp_mpf_check.sv into exp_mpf), and analyzing them for every job
// would attach those checkers and their assumptions to unrelated jobs.
// Harness files per kind:
//   ctrl      formal/em_compositional/ctrl/em_ctrl_checker.sv formal/em_compositional/ctrl/em_ctrl_top.sv
//   unit_*    formal/em_compositional/units/em_unit_contract.sv
//   mag       formal/em_compositional/mag/mag_equiv.sv
//   e2e       formal/em_compositional/e2e/zeta_em_e2e.sv
//   gram      formal/em_compositional/gram/zeta_z_gram.sv
//   limb_mul  formal/em_compositional/arith/limb_mul_check.sv
//   exp_mpf   formal/em_compositional/arith/exp_mpf_check.sv
//   dataflow  formal/em_compositional/dataflow/em_dataflow.sv
// The ROMs these modules read at elaboration are under rtl/common/fn/tables/
// and sim_build/ (generated); see formal/em_compositional/README.md.

// primitives and the multiplier tile (generic-sim; an FPGA tile needs its own proof)
rtl/common/prim/lzc.sv
rtl/common/prim/skid_buffer.sv
rtl/arch/generic-sim/mul_tile.sv

// multi-precision arithmetic
rtl/common/mp/limb_mul.sv
rtl/common/mp/limb_shift.sv
rtl/common/mp/limb_addsub.sv
rtl/common/mp/mpf_mul.sv
rtl/common/mp/mpf_add.sv
rtl/common/mp/mpf_recip.sv

// fixed point and elementary functions
rtl/common/fx/fx_mul_mod1.sv
rtl/common/fn/log_mpf.sv
rtl/common/fn/exp_mpf.sv
rtl/common/fn/cexp_turns.sv
rtl/common/fn/cexp_pipe.sv
rtl/common/fn/theta_turns.sv

// zeta units
rtl/common/zeta/npow_s_kernel.sv
rtl/common/zeta/euler_maclaurin_top.sv
rtl/common/zeta/rs_power_sum.sv
rtl/common/zeta/rs_z_unit.sv

// shared by the mag and e2e harnesses (no bind)
formal/euler_maclaurin/mpf_magnitude.sv
