#!/usr/bin/env bash
# Simulate two back-to-back transactions at one Q16.16 point with Verilator.
#
#   formal/em_compositional/sim/run_point.sh <sigma_raw hex> <t_raw hex> [seed]
#   formal/em_compositional/sim/run_point.sh 8001 e227d
#
# Assertion failures are printed while the replay continues to its second
# result. A seed enables randomized initial state before reset.
# Exit status: 0 when no assertion fired, 3 when at least one fired, anything
# else for a usage, build or simulation error.
# Needs the ROMs from formal/euler_maclaurin/gen_tables.py.
# ZETA_SIM_BUILD sets the build directory, ZETA_SIM_JOBS the build parallelism (default 4).
# ZETA_EPS_EXP and ZETA_EPS_FROM_RE_ONEHALF_EXP match the Jasper settings.
# ZETA_SIGN_BOX="<sigma_raw hex> <t_raw hex>" makes the arguments the low corner
# and this the high corner of a grid cell: the replay then runs the four
# corners and the middle column, and the sign-change assertions. The two sigma
# values must have an even sum. ZETA_BOX_EXPECT_RE/IM (522'h<hex>, as in
# jobs.tsv) enable ap_box_matches_golden in that mode.
# ZETA_EXPECT_RE and ZETA_EXPECT_IM (both or neither, 87'h<hex> as in jobs.tsv)
# enable ap_matches_golden. Without them the packed result is only printed.
set -euo pipefail
[[ $# == 2 || $# == 3 ]] || { sed -n '2,19p' "$0" >&2; exit 2; }
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd -P)
cd -- "$repo"
sigma=${1#0x}
sigma=${sigma#0X}
t=${2#0x}
t=${t#0X}
if [[ ! $sigma =~ ^[0-9a-fA-F]{1,8}$ || ! $t =~ ^[0-9a-fA-F]{1,8}$ ]]; then
    printf 'sigma_raw and t_raw must be 32-bit hexadecimal values\n' >&2
    exit 2
fi
if (( 16#$sigma == 0 || 16#$sigma >= 0x10000 || 16#$t >= 0x80000000 )); then
    printf 'Expected 0 < sigma_raw < 0x10000 and 0 <= t_raw < 0x80000000\n' >&2
    exit 2
fi
printf -v sigma '%08x' "$((16#$sigma))"
printf -v t '%08x' "$((16#$t))"

eps_exp=${ZETA_EPS_EXP:--16}
sigma_eps_exp=${ZETA_EPS_FROM_RE_ONEHALF_EXP:-$eps_exp}
for exponent in "$eps_exp" "$sigma_eps_exp"; do
    if [[ ! $exponent =~ ^-?(0|[1-9][0-9]{0,9})$ ]] ||
       (( exponent < -2147483648 || exponent > 2147483647 )); then
        printf 'EPS exponents must be signed 32-bit decimal integers\n' >&2
        exit 2
    fi
done

expect=()
expect_tag=
if [[ -n ${ZETA_EXPECT_RE:-} || -n ${ZETA_EXPECT_IM:-} ]]; then
    word_re="^87'h([0-7][0-9a-fA-F]{21}|[0-9a-fA-F]{1,21})$"
    if [[ ! ${ZETA_EXPECT_RE:-} =~ $word_re || ! ${ZETA_EXPECT_IM:-} =~ $word_re ]]; then
        printf "Set both ZETA_EXPECT_RE and ZETA_EXPECT_IM to 87'h<hex> literals, or neither\n" >&2
        exit 2
    fi
    expect=("-DZETA_EXPECT_RE=$ZETA_EXPECT_RE" "-DZETA_EXPECT_IM=$ZETA_EXPECT_IM")
    expect_tag=_${ZETA_EXPECT_RE#*h}_${ZETA_EXPECT_IM#*h}
fi

sigma_hi=$sigma
t_hi=$t
box=()
box_tag=
if [[ -n ${ZETA_SIGN_BOX:-} ]]; then
    read -r sigma_hi t_hi extra <<<"$ZETA_SIGN_BOX"
    sigma_hi=${sigma_hi#0x}
    t_hi=${t_hi#0x}
    if [[ -n ${extra:-} || ! $sigma_hi =~ ^[0-9a-fA-F]{1,8}$ || ! $t_hi =~ ^[0-9a-fA-F]{1,8}$ ]] ||
       (( 16#$sigma_hi <= 16#$sigma || 16#$sigma_hi >= 0x10000 ||
          16#$t_hi <= 16#$t || 16#$t_hi >= 0x80000000 ||
          (16#$sigma_hi + 16#$sigma) % 2 != 0 )); then
        printf 'ZETA_SIGN_BOX must be "<sigma_raw hex> <t_raw hex>" above the low corner, sigma sum even\n' >&2
        exit 2
    fi
    if (( ${#expect[@]} )); then
        printf 'Use ZETA_BOX_EXPECT_RE/IM, not ZETA_EXPECT_RE/IM, with ZETA_SIGN_BOX\n' >&2
        exit 2
    fi
    printf -v sigma_hi '%08x' "$((16#$sigma_hi))"
    printf -v t_hi '%08x' "$((16#$t_hi))"
    box=(-DZETA_SIGN_BOX=1)
    box_tag=_box_${sigma_hi}_${t_hi}
    if [[ -n ${ZETA_BOX_EXPECT_RE:-} || -n ${ZETA_BOX_EXPECT_IM:-} ]]; then
        words="^522'h([0-3][0-9a-fA-F]{130}|[0-9a-fA-F]{1,130})$"
        if [[ ! ${ZETA_BOX_EXPECT_RE:-} =~ $words || ! ${ZETA_BOX_EXPECT_IM:-} =~ $words ]]; then
            printf "Set both ZETA_BOX_EXPECT_RE and ZETA_BOX_EXPECT_IM to 522'h<hex> literals, or neither\n" >&2
            exit 2
        fi
        box+=("-DZETA_BOX_EXPECT_RE=$ZETA_BOX_EXPECT_RE" "-DZETA_BOX_EXPECT_IM=$ZETA_BOX_EXPECT_IM")
        box_tag+=_$(printf "%s" "$ZETA_BOX_EXPECT_RE$ZETA_BOX_EXPECT_IM" | cksum | cut -d" " -f1)
    fi
fi

for rom in entries_released inv_np2 bern; do
    if [[ ! -r sim_build/zeta_formal/$rom.mem ]]; then
        printf 'Missing %s. Run python3 formal/euler_maclaurin/gen_tables.py first.\n' "sim_build/zeta_formal/$rom.mem" >&2
        exit 1
    fi
done
here=formal/em_compositional
# GNU Make cannot build under a path with spaces, so fall back to TMPDIR.
build_root=${ZETA_SIM_BUILD:-$repo/sim_build/zeta_compositional}
if [[ $build_root == *[[:space:]]* ]]; then build_root=${TMPDIR:-/tmp}/zeta_compositional_sim; fi
if [[ $build_root == *[[:space:]]* ]]; then build_root=/tmp/zeta_compositional_sim; fi
mkdir -p -- "$build_root"
build=$build_root/sim_${sigma}_${t}_${eps_exp}_${sigma_eps_exp}${expect_tag}${box_tag}

verilator --binary --assert --timing -Wno-fatal -Wno-lint -Wno-style -Wno-MULTITOP -O2 -j "${ZETA_SIM_JOBS:-4}" \
    "-DZETA_SIGMA_LO=32'h$sigma" "-DZETA_SIGMA_HI=32'h$sigma_hi" \
    "-DZETA_T_LO=32'h$t" "-DZETA_T_HI=32'h$t_hi" \
    ${box[@]+"${box[@]}"} \
    "-DZETA_EPS_EXP=$eps_exp" "-DZETA_EPS_FROM_RE_ONEHALF_EXP=$sigma_eps_exp" \
    ${expect[@]+"${expect[@]}"} \
    --top tb_point --Mdir "$build" -o sim \
    rtl/common/prim/lzc.sv rtl/common/prim/skid_buffer.sv rtl/arch/generic-sim/mul_tile.sv \
    rtl/common/mp/limb_mul.sv rtl/common/mp/limb_shift.sv rtl/common/mp/limb_addsub.sv \
    rtl/common/mp/mpf_mul.sv rtl/common/mp/mpf_add.sv rtl/common/fx/fx_mul_mod1.sv \
    rtl/common/fn/exp_mpf.sv rtl/common/fn/cexp_turns.sv rtl/common/zeta/npow_s_kernel.sv \
    rtl/common/zeta/euler_maclaurin_top.sv formal/euler_maclaurin/mpf_magnitude.sv \
    $here/e2e/zeta_em_e2e.sv $here/ctrl/em_ctrl_checker.sv $here/ctrl/em_ctrl_top.sv \
    $here/sim/tb_point.sv > "$build.log" 2>&1 || { tail -20 "$build.log" >&2; exit 1; }

args=(+verilator+error+limit+1000)
if [[ $# == 3 ]]; then args+=(+verilator+rand+reset+2 "+verilator+seed+$3"); fi
printf 'POINT sigma_raw=0x%s t_raw=0x%s EPS=2^%s sigma_tolerance=2^%s\n' "$sigma" "$t" "$eps_exp" "$sigma_eps_exp"
status=0
output=$("$build/sim" "${args[@]}" 2>&1) || status=$?
printf '%s\n' "$output" | grep -v -e '^- ' -e '^-Info' || true
if (( status != 0 )); then exit "$status"; fi
if grep -q '%Error' <<<"$output"; then
    printf 'At least one assertion fired, see the %%Error lines above.\n' >&2
    exit 3
fi
