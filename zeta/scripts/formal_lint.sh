#!/usr/bin/env bash
# Elaborate every formal top with the macro combinations the Jasper scripts use.
#
#   scripts/formal_lint.sh [verilator|slang|all]
#
# The file lists mirror formal/euler_maclaurin/run.tcl and
# formal/em_compositional/run.tcl. No ROM is needed: $readmemh is not
# evaluated at elaboration. Runs from any directory; needs bash >= 3.2.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

tool=${1:-all}
case "$tool" in verilator|slang|all) ;; *) echo "usage: $0 [verilator|slang|all]" >&2; exit 2 ;; esac

rtl=(
    rtl/common/prim/lzc.sv rtl/common/prim/skid_buffer.sv rtl/arch/generic-sim/mul_tile.sv
    rtl/common/mp/limb_mul.sv rtl/common/mp/limb_shift.sv rtl/common/mp/limb_addsub.sv
    rtl/common/mp/mpf_mul.sv rtl/common/mp/mpf_add.sv rtl/common/fx/fx_mul_mod1.sv
    rtl/common/fn/exp_mpf.sv rtl/common/fn/cexp_turns.sv rtl/common/zeta/npow_s_kernel.sv
    rtl/common/zeta/euler_maclaurin_top.sv
)
mag=formal/euler_maclaurin/mpf_magnitude.sv
comp=formal/em_compositional
point=("-DZETA_SIGMA_LO=32'h00008000" "-DZETA_SIGMA_HI=32'h00008000"
       "-DZETA_T_LO=32'h000e227d" "-DZETA_T_HI=32'h000e227d"
       -DZETA_EPS_EXP=-16 -DZETA_EPS_FROM_RE_ONEHALF_EXP=-16)

failed=0
check() {  # check <label> <top> <defines and sources...>
    local label=$1 top=$2
    shift 2
    if [[ $tool != slang ]]; then
        if verilator --lint-only --assert --timing -Wno-fatal -Wno-MULTITOP \
                --top-module "$top" "$@" > /dev/null 2> "$log"; then
            printf 'ok    verilator %s\n' "$label"
        else
            printf 'FAIL  verilator %s\n' "$label"; grep -E '^%Error' "$log" || true; failed=1
        fi
    fi
    if [[ $tool != verilator ]]; then
        if slang --top "$top" "$@" > "$log" 2>&1; then
            printf 'ok    slang     %s\n' "$label"
        else
            printf 'FAIL  slang     %s\n' "$label"; grep -E 'error:' "$log" || true; failed=1
        fi
    fi
}
log=$(mktemp)
trap 'rm -f "$log"' EXIT

for case_id in 0 1 2; do
    check "euler_maclaurin case $case_id" zeta_em_formal -DZETA_CASE=$case_id \
        "${rtl[@]}" $mag formal/euler_maclaurin/zeta_em_formal.sv
done
check "ctrl" em_ctrl_top "${rtl[@]}" $comp/ctrl/em_ctrl_checker.sv $comp/ctrl/em_ctrl_top.sv
check "ctrl bounded" em_ctrl_top -DZETA_CTRL_N_BOUND=6 -DZETA_CTRL_M_BOUND=4 \
    "${rtl[@]}" $comp/ctrl/em_ctrl_checker.sv $comp/ctrl/em_ctrl_top.sv
for unit in mul add npow; do
    check "unit_$unit" em_unit_${unit}_top "${rtl[@]}" $comp/units/em_unit_contract.sv
done
for normalized in 1 0; do
    check "mag normalized=$normalized" mag_equiv -DZETA_EPS_EXP=-16 \
        -DZETA_MAG_ASSUME_NORMALIZED=$normalized $mag $comp/mag/mag_equiv.sv
done
check "e2e released box" zeta_em_e2e "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv
check "e2e point" zeta_em_e2e "${point[@]}" -DZETA_ENTRY_ROWS=43 \
    "-DZETA_EXPECT_RE=87'h0fffecb12ece85ba6398ac" "-DZETA_EXPECT_IM=87'h1fffef8b1e6d66d0fccd7c" \
    "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv
check "e2e window" zeta_em_e2e "-DZETA_SIGMA_LO=32'h00007ffc" "-DZETA_SIGMA_HI=32'h00008004" \
    "-DZETA_T_LO=32'h000e227d" "-DZETA_T_HI=32'h000e227d" -DZETA_ENTRY_ROWS=43 \
    "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv
check "e2e sign box" zeta_em_e2e -DZETA_SIGN_BOX=1 "-DZETA_SIGMA_LO=32'h00007fff" \
    "-DZETA_SIGMA_HI=32'h00008001" "-DZETA_T_LO=32'h000e227d" "-DZETA_T_HI=32'h000e227e" \
    -DZETA_ENTRY_ROWS=43 "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv
check "e2e symbolic box" zeta_em_e2e -DZETA_SYMBOLIC_BOX=1 \
    "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv
# Use valid packed constants to exercise the certificate elaboration guards.
check "e2e off-line certificate" zeta_em_e2e -DZETA_CERTIFY_OFFLINE=1 \
    "-DZETA_SIGMA_LO=32'h00007fff" "-DZETA_SIGMA_HI=32'h00007fff" \
    "-DZETA_T_LO=32'h000e227d" "-DZETA_T_HI=32'h000e227d" \
    "-DZETA_CERT_RTL_LO=87'h0000018000000000000000" \
    "-DZETA_CERT_RTL_HI=87'h0000018000000000000000" \
    "-DZETA_CERT_ERROR=87'h0000008000000000000000" \
    "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv
for snap_m in 50 2; do
    snap_tag=""
    if [[ $snap_m != 50 ]]; then snap_tag=_m$snap_m; fi
    snap_file=$comp/e2e/snapshots/first_zero_neighbor${snap_tag}_d200.sv
    check "e2e snapshot d200 M=$snap_m" zeta_em_e2e_snapshot -DZETA_CERTIFY_OFFLINE=1 \
        -DZETA_EM_M=$snap_m \
        "-DZETA_SIGMA_LO=32'h00008001" "-DZETA_SIGMA_HI=32'h00008001" \
        "-DZETA_T_LO=32'h000e227d" "-DZETA_T_HI=32'h000e227d" \
        "-DZETA_CERT_RTL_LO=87'h0ffff09eb27e78e4adf9d6" \
        "-DZETA_CERT_RTL_HI=87'h0ffff1843f6964be90fade" \
        "-DZETA_CERT_ERROR=87'h0fffeed398a8a130e7f7cd" \
        "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv "$snap_file"
done
# The bound tables of the formal runs (run.tcl ZETA_ROM_BIND=1) need the
# generated sim_build/zeta_formal/rom_bind.sv (formal/em_compositional/rom_bind.py).
if [[ -r sim_build/zeta_formal/rom_bind.sv ]]; then
    check "e2e point, bound tables" zeta_em_e2e "${point[@]}" -DZETA_ROM_BIND=1 \
        "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv sim_build/zeta_formal/rom_bind.sv
    check "e2e snapshot d200 M=2, bound tables" zeta_em_e2e_snapshot -DZETA_CERTIFY_OFFLINE=1 \
        -DZETA_EM_M=2 -DZETA_ROM_BIND=1 \
        "-DZETA_SIGMA_LO=32'h00008001" "-DZETA_SIGMA_HI=32'h00008001" \
        "-DZETA_T_LO=32'h000e227d" "-DZETA_T_HI=32'h000e227d" \
        "-DZETA_CERT_RTL_LO=87'h0ffff09eb27e78e4adf9d6" \
        "-DZETA_CERT_RTL_HI=87'h0ffff1843f6964be90fade" \
        "-DZETA_CERT_ERROR=87'h0fffeed398a8a130e7f7cd" \
        "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv $comp/e2e/snapshots/first_zero_neighbor_m2_d200.sv \
        sim_build/zeta_formal/rom_bind.sv
else
    printf 'skip  e2e with bound tables: no sim_build/zeta_formal/rom_bind.sv\n'
fi
check "e2e off-line certificate M=2" zeta_em_e2e -DZETA_CERTIFY_OFFLINE=1 -DZETA_EM_M=2 \
    "-DZETA_SIGMA_LO=32'h00007fff" "-DZETA_SIGMA_HI=32'h00007fff" \
    "-DZETA_T_LO=32'h000e227d" "-DZETA_T_HI=32'h000e227d" \
    "-DZETA_CERT_RTL_LO=87'h0000018000000000000000" \
    "-DZETA_CERT_RTL_HI=87'h0000018000000000000000" \
    "-DZETA_CERT_ERROR=87'h0000008000000000000000" \
    "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv
check "e2e symmetry assume" zeta_em_e2e -DZETA_ASSUME_SYMMETRY=1 \
    "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv
check "e2e RH path box" zeta_em_e2e -DZETA_RH_PATH=1 -DZETA_PATH_STEPS=1 -DZETA_EM_M=2 \
    -DZETA_EPS_EXP=-14 -DZETA_EPS_FROM_RE_ONEHALF_EXP=-16 \
    "-DZETA_PATH_CANDIDATE_T=32'h000e227d" \
    "-DZETA_SIGMA_LO=32'h00007ff8" "-DZETA_SIGMA_HI=32'h00008008" \
    "-DZETA_T_LO=32'h000e2275" "-DZETA_T_HI=32'h000e2285" \
    "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv
check "e2e RH path point" zeta_em_e2e -DZETA_RH_PATH=1 \
    "-DZETA_SIGMA_LO=32'h00008001" "-DZETA_SIGMA_HI=32'h00008001" \
    "-DZETA_T_LO=32'h000e227d" "-DZETA_T_HI=32'h000e227d" \
    "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv
gram_rtl=(rtl/common/prim/lzc.sv rtl/arch/generic-sim/mul_tile.sv rtl/common/mp/limb_mul.sv rtl/common/mp/limb_shift.sv rtl/common/mp/limb_addsub.sv rtl/common/mp/mpf_mul.sv rtl/common/mp/mpf_add.sv rtl/common/mp/mpf_recip.sv rtl/common/fx/fx_mul_mod1.sv rtl/common/fn/log_mpf.sv rtl/common/fn/exp_mpf.sv rtl/common/fn/cexp_turns.sv rtl/common/fn/cexp_pipe.sv rtl/common/fn/theta_turns.sv rtl/common/zeta/rs_power_sum.sv rtl/common/zeta/rs_z_unit.sv)
check "gram" zeta_z_gram "${gram_rtl[@]}" $comp/gram/zeta_z_gram.sv
check "dataflow" em_dataflow_top "${rtl[@]}" $comp/dataflow/em_dataflow.sv
check "dataflow bounded" em_dataflow_top -DZETA_DF_N_BOUND=2 -DZETA_DF_M_BOUND=2 \
    "${rtl[@]}" $comp/dataflow/em_dataflow.sv
check "grid theorem" zeta_grid_zero_theorem $comp/theorem/zeta_grid_zero_theorem.sv
for limbs in 1 2 3; do
    check "limb_mul z$((64 * limbs))" limb_mul_check_top -DZETA_LIMBS=$limbs rtl/common/mp/limb_mul.sv \
        rtl/arch/generic-sim/mul_tile.sv $comp/arith/limb_mul_check.sv
done
for width in 64 128; do
    check "exp_mpf w$width" exp_mpf_check_top -DZETA_EXP_W=$width rtl/common/fn/exp_mpf.sv \
        $comp/arith/exp_mpf_check.sv
done
check "sim tb_point" tb_point "${point[@]}" "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv \
    $comp/ctrl/em_ctrl_checker.sv $comp/ctrl/em_ctrl_top.sv $comp/sim/tb_point.sv

exit $failed
