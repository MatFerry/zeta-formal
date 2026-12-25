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
# Assume 2 on the whole box (lift 4) and on a window below t = 96 (lift 1).
check "e2e xi column assume" zeta_em_e2e -DZETA_ASSUME_SYMMETRY=1 -DZETA_ASSUME_XI_COLUMN=1 \
    -DZETA_XI_CLAIM_EPS_EXP=-16 -DZETA_EPS_EXP=-12 -DZETA_EPS_FROM_RE_ONEHALF_EXP=-10 \
    "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv
check "e2e xi column window" zeta_em_e2e -DZETA_ASSUME_XI_COLUMN=1 \
    "-DZETA_T_LO=32'h00000000" "-DZETA_T_HI=32'h00600000" \
    -DZETA_XI_CLAIM_EPS_EXP=-16 -DZETA_EPS_EXP=-15 -DZETA_EPS_FROM_RE_ONEHALF_EXP=-10 \
    "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv
# A point job of a path plan: words made at M = 2 (ZETA_EXPECT_EM_M).
check "e2e point M=2 golden" zeta_em_e2e "-DZETA_SIGMA_LO=32'h00008001" "-DZETA_SIGMA_HI=32'h00008001" \
    "-DZETA_T_LO=32'h000e227d" "-DZETA_T_HI=32'h000e227d" -DZETA_EPS_EXP=-14 -DZETA_EPS_FROM_RE_ONEHALF_EXP=-16 \
    -DZETA_EM_M=2 -DZETA_EXPECT_EM_M=2 "-DZETA_EXPECT_RE=87'h0ffff0d3ce9215cf34656c" \
    "-DZETA_EXPECT_IM=87'h1fffee9560c82c703b49cc" "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv
check "e2e counterexample witness" zeta_em_e2e -DZETA_CEX_WITNESS=1 -DZETA_ASSUME_SYMMETRY=1 \
    "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv
# Default run_rh.tcl profile. Jasper applies the tile black box and stopats.
check "e2e RH all assumptions" zeta_em_e2e -DZETA_CEX_WITNESS=1 -DZETA_EM_M=50 \
    -DZETA_ASSUME_SYMMETRY=1 -DZETA_ASSUME_XI_COLUMN=1 -DZETA_XI_CLAIM_EPS_EXP=-16 \
    -DZETA_EPS_EXP=-12 -DZETA_EPS_FROM_RE_ONEHALF_EXP=-16 \
    "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv run_assume_theorem.sv
# Stage 3 of the split path proof: the datapath replaced by a path oracle,
# written by rh_path_plan.py oracle from a two-point plan made up here.
oracle_dir=$(mktemp -d)
trap 'rm -f "$log"; rm -rf "$oracle_dir"' EXIT
oracle_settings="eps_exp=-14 eps1_exp=-16 em_m=2 path_steps=1 t_cand=0x000e227d sigma=0x00007ff8..0x00008008 t=0x000e2275..0x000e2285 rom=00000000000000000000000000000000"
{
    printf '# settings: %s\n' "$oracle_settings"
    printf 'start\t0x00008003\t0x000e227d\tconverged\t1\t0x00008000\t0x000e227d\n'
    printf "word\t0x00008003\t0x000e227d\t87'h0ffff0d3ce9215cf34656c\t87'h1fffee9560c82c703b49cc\t1\t0\t0\n"
    printf "word\t0x00008004\t0x000e227d\t87'h0ffff0d3ce9215cf34656c\t87'h1fffee9560c82c703b49cc\t0\t0\t0\n"
} > "$oracle_dir/plan.tsv"
if python3 $comp/rh_path_plan.py oracle --plan "$oracle_dir/plan.tsv" --out "$oracle_dir/oracle.sv" \
        --settings "$oracle_settings" > /dev/null; then
    check "e2e RH path oracle" zeta_em_e2e -DZETA_RH_PATH=1 -DZETA_PATH_ORACLE=1 -DZETA_PATH_STEPS=1 \
        -DZETA_EM_M=2 -DZETA_EPS_EXP=-14 -DZETA_EPS_FROM_RE_ONEHALF_EXP=-16 \
        "-DZETA_PATH_CANDIDATE_T=32'h000e227d" \
        "-DZETA_SIGMA_LO=32'h00007ff8" "-DZETA_SIGMA_HI=32'h00008008" \
        "-DZETA_T_LO=32'h000e2275" "-DZETA_T_HI=32'h000e2285" \
        "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv "$oracle_dir/oracle.sv"
else
    printf 'FAIL  rh_path_plan.py oracle\n'; failed=1
fi
# The committed path plan at the first zero: a point job from its snapshot
# (point mode, M = 2, bound tables), and the oracle of all its words.
plan_dir=$comp/rh_path/t000e227d_r1_s1_m2
plan_snap=$plan_dir/snapshots/p00008001_000e227d_d200.sv
if [[ -r $plan_dir/plan.tsv && -r $plan_snap && -r sim_build/zeta_formal/rom_bind.sv ]]; then
    check "e2e plan snapshot job (point mode)" zeta_em_e2e_snapshot -DZETA_EM_M=2 -DZETA_ROM_BIND=1 -DZETA_ONE_REQUEST=1 \
        "-DZETA_SIGMA_LO=32'h00008001" "-DZETA_SIGMA_HI=32'h00008001" \
        "-DZETA_T_LO=32'h000e227d" "-DZETA_T_HI=32'h000e227d" \
        -DZETA_EPS_EXP=-14 -DZETA_EPS_FROM_RE_ONEHALF_EXP=-16 -DZETA_EXPECT_EM_M=2 \
        "-DZETA_EXPECT_RE=87'h0ffff0d3ce9215cf34656c" "-DZETA_EXPECT_IM=87'h1fffee9560c82c703b49cc" \
        "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv "$plan_snap" sim_build/zeta_formal/rom_bind.sv
    plan_settings=$(sed -n 's/^# settings: //p' "$plan_dir/plan.tsv")
    if python3 $comp/rh_path_plan.py oracle --plan "$plan_dir/plan.tsv" --out "$oracle_dir/plan_oracle.sv" \
            --settings "$plan_settings" > /dev/null; then
        check "e2e RH path oracle (committed plan)" zeta_em_e2e -DZETA_RH_PATH=1 -DZETA_PATH_ORACLE=1 \
            -DZETA_PATH_STEPS=1 -DZETA_EM_M=2 -DZETA_EPS_EXP=-14 -DZETA_EPS_FROM_RE_ONEHALF_EXP=-16 \
            "-DZETA_PATH_CANDIDATE_T=32'h000e227d" \
            "-DZETA_SIGMA_LO=32'h00007ff8" "-DZETA_SIGMA_HI=32'h00008008" \
            "-DZETA_T_LO=32'h000e2275" "-DZETA_T_HI=32'h000e2285" \
            "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv "$oracle_dir/plan_oracle.sv"
    else
        printf 'FAIL  rh_path_plan.py oracle (committed plan)\n'; failed=1
    fi
else
    printf 'skip  e2e path plan cases: no committed plan, snapshot or rom_bind.sv\n'
fi
# A certificate job of the committed plan (rh_cert_plan.py): its defines
# from jobs.tsv, its certificate-mode snapshot, M = 2, bound tables.
cert_dir=$comp/rh_certs/t000e227d_r1_s1_m2
cert_line=$(grep -m1 'ZETA_SIGMA_LO=32.h00008001.*ZETA_T_LO=32.h000e227d' "$cert_dir/jobs.tsv" 2>/dev/null || true)
if [[ -n $cert_line && -r sim_build/zeta_formal/rom_bind.sv ]]; then
    cert_defs=()
    cert_snap=
    IFS=$'\t' read -r -a cert_fields <<<"$cert_line"
    for field in "${cert_fields[@]}"; do
        case $field in
            ZETA_CERT*|ZETA_SIGMA_*|ZETA_T_*|ZETA_EM_M=*) cert_defs+=("-D$field") ;;
            ZETA_SNAPSHOT=*) cert_snap=${field#ZETA_SNAPSHOT=} ;;
        esac
    done
    if [[ -z $cert_snap ]]; then
        check "e2e certificate job (committed plan, from reset)" zeta_em_e2e -DZETA_CERTIFY_OFFLINE=1 \
            -DZETA_ROM_BIND=1 "${cert_defs[@]}" \
            "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv sim_build/zeta_formal/rom_bind.sv
    elif [[ -r $cert_snap ]]; then
        check "e2e certificate job (committed plan)" zeta_em_e2e_snapshot -DZETA_CERTIFY_OFFLINE=1 \
            -DZETA_ROM_BIND=1 "${cert_defs[@]}" \
            "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv "$cert_snap" sim_build/zeta_formal/rom_bind.sv
    else
        printf 'FAIL  e2e certificate job: %s is missing\n' "$cert_snap"; failed=1
    fi
else
    printf 'skip  e2e certificate job: no committed certificates or rom_bind.sv\n'
fi
# An on-line job of the same directory (sign of Hardy's Z, ZETA_CERT_ON_LINE).
sign_line=$(grep -m1 'ZETA_JOB=sign_.*ZETA_SIGMA_LO=32.h00008000' "$cert_dir/jobs.tsv" 2>/dev/null || true)
if [[ -n $sign_line && -r sim_build/zeta_formal/rom_bind.sv ]]; then
    sign_defs=()
    sign_snap=
    IFS=$'\t' read -r -a sign_fields <<<"$sign_line"
    for field in "${sign_fields[@]}"; do
        case $field in
            ZETA_CERT*|ZETA_SIGMA_*|ZETA_T_*|ZETA_EM_M=*) sign_defs+=("-D$field") ;;
            ZETA_SNAPSHOT=*) sign_snap=${field#ZETA_SNAPSHOT=} ;;
        esac
    done
    if [[ -z $sign_snap ]]; then
        check "e2e on-line certificate job (sign of Z, from reset)" zeta_em_e2e -DZETA_CERTIFY_OFFLINE=1 \
            -DZETA_ROM_BIND=1 "${sign_defs[@]}" \
            "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv sim_build/zeta_formal/rom_bind.sv
    elif [[ -r $sign_snap ]]; then
        check "e2e on-line certificate job (sign of Z)" zeta_em_e2e_snapshot -DZETA_CERTIFY_OFFLINE=1 \
            -DZETA_ROM_BIND=1 "${sign_defs[@]}" \
            "${rtl[@]}" $mag $comp/e2e/zeta_em_e2e.sv "$sign_snap" sim_build/zeta_formal/rom_bind.sv
    else
        printf 'FAIL  e2e on-line certificate job: %s is missing\n' "$sign_snap"; failed=1
    fi
else
    printf 'skip  e2e on-line certificate job: no sign-change jobs or rom_bind.sv\n'
fi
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
