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
# ZETA_CERTIFY_OFFLINE=1 with ZETA_CERT_COMPONENT, ZETA_CERT_NEGATIVE and
# ZETA_CERT_RTL_LO/RTL_HI/ERROR (as in run_first_zero_neighbor.tcl) replays the
# off-line certificate case: one request and the ap_offline_* assertions.
# ZETA_CERT_ON_LINE=1 with it certifies a point on sigma = 1/2 (sign of Z).
# ZETA_ONE_REQUEST=1 (point runs) asks once instead of twice, as the snapshot
# point jobs of a path plan run (rh_path_plan.py).
# ZETA_RH_PATH=1 walks the Newton path of the harness from the point and prints
# each request and the candidate it ends on. ZETA_PATH_STEPS (1 to 16, default
# 4) bounds the moves; ZETA_PATH_CANDIDATE_T=<t_raw hex> enables
# ap_path_one_candidate. It needs sigma_raw <= 0xfffe and ZETA_EPS_EXP <= -10.
# ZETA_PATH_BOX="<sigma_raw hex> <t_raw hex>" (with ZETA_RH_PATH=1) builds the
# harness over the box from the arguments to this corner, as the formal path
# runs do. ZETA_SIM_STARTS=<file> (lines "<sigma_raw hex> <t_raw hex>") then
# runs that one build once per line, from that start, each run after a
# "START <sigma> <t>" line (rh_path_plan.py reads them).
# ZETA_SIM_VCD=<absolute path> dumps every signal to that VCD (trace_snapshot.py).
# ZETA_EM_M=<1..50> sets the number of Bernoulli terms (default 50); the golden
# words and trace_replay.py assume 50, so ZETA_EXPECT_* and ZETA_BOX_EXPECT_*
# need 50. trace_snapshot.py records M from the VCD (snapshot files at M != 50
# are named first_zero_neighbor_m<M>_d<D>.sv).
# ZETA_ROM_BIND=1 builds the tables the way the formal runs do: the constants
# of sim_build/zeta_formal/rom_bind.sv (formal/em_compositional/rom_bind.py;
# three modules the harness instantiates, one per table, and modules bound
# into exp_mpf and cexp_turns) instead of the initial $readmemh loads. It checks
# the md5 of each listed .mem file and every row against them (rom_bind.py
# --check), as run.tcl does (ZETA_ROM_BIND_NO_MD5=1 and
# ZETA_ROM_BIND_NO_VALUE_CHECK=1 skip those).
set -euo pipefail
[[ $# == 2 || $# == 3 ]] || { sed -n '2,47p' "$0" >&2; exit 2; }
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

cert=()
cert_tag=
if [[ ${ZETA_CERTIFY_OFFLINE:-0} == 1 ]]; then
    if [[ -n ${ZETA_SIGN_BOX:-} || ${#expect[@]} != 0 ]]; then
        printf 'ZETA_CERTIFY_OFFLINE excludes ZETA_SIGN_BOX and ZETA_EXPECT_RE/IM\n' >&2
        exit 2
    fi
    word_re="^87'h[0-9a-fA-F]{1,22}$"
    for name in ZETA_CERT_RTL_LO ZETA_CERT_RTL_HI ZETA_CERT_ERROR; do
        if [[ ! ${!name:-} =~ $word_re ]]; then
            printf "Set %s to an 87'h<hex> literal\n" "$name" >&2
            exit 2
        fi
    done
    for name in ZETA_CERT_COMPONENT ZETA_CERT_NEGATIVE; do
        if [[ ! ${!name:-} =~ ^[01]$ ]]; then
            printf 'Set %s to 0 or 1\n' "$name" >&2
            exit 2
        fi
    done
    if [[ ! ${ZETA_CERT_ON_LINE:-0} =~ ^[01]$ ]]; then
        printf 'ZETA_CERT_ON_LINE must be 0 or 1\n' >&2
        exit 2
    fi
    cert=(-DZETA_CERTIFY_OFFLINE=1 "-DZETA_CERT_COMPONENT=$ZETA_CERT_COMPONENT"
          "-DZETA_CERT_NEGATIVE=$ZETA_CERT_NEGATIVE" "-DZETA_CERT_RTL_LO=$ZETA_CERT_RTL_LO"
          "-DZETA_CERT_RTL_HI=$ZETA_CERT_RTL_HI" "-DZETA_CERT_ERROR=$ZETA_CERT_ERROR"
          "-DZETA_CERT_ON_LINE=${ZETA_CERT_ON_LINE:-0}")
    cert_tag=_cert_$(printf "%s" "${cert[*]}" | cksum | cut -d" " -f1)
elif [[ ${ZETA_CERTIFY_OFFLINE:-0} != 0 ]]; then
    printf 'ZETA_CERTIFY_OFFLINE must be 0 or 1\n' >&2
    exit 2
fi
one=()
one_tag=
case ${ZETA_ONE_REQUEST:-0} in
    0) ;;
    1)
        if [[ ${ZETA_CERTIFY_OFFLINE:-0} == 1 || -n ${ZETA_SIGN_BOX:-} || ${ZETA_RH_PATH:-0} == 1 ]]; then
            printf 'ZETA_ONE_REQUEST applies to point runs only\n' >&2
            exit 2
        fi
        one=(-DZETA_ONE_REQUEST=1)
        one_tag=_one
        ;;
    *) printf 'ZETA_ONE_REQUEST must be 0 or 1\n' >&2; exit 2 ;;
esac

path=()
path_tag=
if [[ ${ZETA_RH_PATH:-0} == 1 ]]; then
    if [[ -n ${ZETA_SIGN_BOX:-} || ${#expect[@]} != 0 || ${#cert[@]} != 0 ]]; then
        printf 'ZETA_RH_PATH excludes ZETA_SIGN_BOX, ZETA_CERTIFY_OFFLINE and ZETA_EXPECT_RE/IM\n' >&2
        exit 2
    fi
    path_steps=${ZETA_PATH_STEPS:-4}
    if [[ ! $path_steps =~ ^[1-9][0-9]?$ ]] || (( path_steps > 16 )); then
        printf 'ZETA_PATH_STEPS must be an integer from 1 to 16\n' >&2
        exit 2
    fi
    if (( 16#$sigma > 0xfffe || eps_exp > -10 )); then
        printf 'ZETA_RH_PATH needs sigma_raw <= 0xfffe and ZETA_EPS_EXP <= -10\n' >&2
        exit 2
    fi
    path=(-DZETA_RH_PATH=1 "-DZETA_PATH_STEPS=$path_steps")
    path_tag=_path$path_steps
    if [[ -n ${ZETA_PATH_CANDIDATE_T:-} ]]; then
        candidate=${ZETA_PATH_CANDIDATE_T#0x}
        if [[ ! $candidate =~ ^[0-9a-fA-F]{1,8}$ ]] || (( 16#$candidate >= 0x80000000 )); then
            printf 'ZETA_PATH_CANDIDATE_T must be a t_raw hexadecimal value below 0x80000000\n' >&2
            exit 2
        fi
        printf -v candidate '%08x' "$((16#$candidate))"
        path+=("-DZETA_PATH_CANDIDATE_T=32'h$candidate")
        path_tag+=_$candidate
    fi
    if [[ -n ${ZETA_PATH_BOX:-} ]]; then
        read -r sigma_hi t_hi extra <<<"$ZETA_PATH_BOX"
        sigma_hi=${sigma_hi#0x}
        t_hi=${t_hi#0x}
        if [[ -n ${extra:-} || ! $sigma_hi =~ ^[0-9a-fA-F]{1,8}$ || ! $t_hi =~ ^[0-9a-fA-F]{1,8}$ ]] ||
           (( 16#$sigma_hi <= 16#$sigma || 16#$sigma_hi > 0xfffe ||
              16#$t_hi <= 16#$t || 16#$t_hi >= 0x80000000 )); then
            printf 'ZETA_PATH_BOX must be "<sigma_raw hex> <t_raw hex>" above the low corner on both axes, sigma <= 0xfffe\n' >&2
            exit 2
        fi
        printf -v sigma_hi '%08x' "$((16#$sigma_hi))"
        printf -v t_hi '%08x' "$((16#$t_hi))"
        path_tag+=_box_${sigma_hi}_${t_hi}
    fi
elif [[ -n ${ZETA_PATH_BOX:-} ]]; then
    printf 'ZETA_PATH_BOX needs ZETA_RH_PATH=1\n' >&2
    exit 2
elif [[ ${ZETA_RH_PATH:-0} != 0 ]]; then
    printf 'ZETA_RH_PATH must be 0 or 1\n' >&2
    exit 2
elif [[ -n ${ZETA_PATH_STEPS:-}${ZETA_PATH_CANDIDATE_T:-} ]]; then
    printf 'ZETA_PATH_STEPS and ZETA_PATH_CANDIDATE_T need ZETA_RH_PATH=1\n' >&2
    exit 2
fi

if [[ -n ${ZETA_SIM_STARTS:-} ]]; then
    # A fixed point folds the inputs to constants: the plusargs would be ignored.
    if [[ -z ${ZETA_PATH_BOX:-} || -n ${ZETA_SIM_VCD:-} || ! -r $ZETA_SIM_STARTS ]]; then
        printf 'ZETA_SIM_STARTS needs ZETA_PATH_BOX, no ZETA_SIM_VCD, and a readable file\n' >&2
        exit 2
    fi
fi

trace=()
trace_tag=
if [[ -n ${ZETA_SIM_VCD:-} ]]; then
    if [[ ${ZETA_SIM_VCD} != /* || ${ZETA_SIM_VCD} == *[[:space:]\"]* ]]; then
        printf 'ZETA_SIM_VCD must be an absolute path without spaces or quotes\n' >&2
        exit 2
    fi
    # Default limits drop signals wider than 256 bits and arrays over 32 entries.
    trace=(--trace --trace-underscore --trace-max-width 4096 --trace-max-array 1024
           "-DZETA_SIM_VCD=\"$ZETA_SIM_VCD\"")
    trace_tag=_vcd_$(printf "%s" "$ZETA_SIM_VCD" | cksum | cut -d" " -f1)
fi

em_m=${ZETA_EM_M:-50}
if [[ ! $em_m =~ ^[1-9][0-9]?$ ]] || (( em_m > 50 )); then
    printf 'ZETA_EM_M must be an integer from 1 to 50\n' >&2
    exit 2
fi
em_m_tag=
if (( em_m != 50 )); then
    if [[ -n ${ZETA_EXPECT_RE:-}${ZETA_EXPECT_IM:-}${ZETA_BOX_EXPECT_RE:-}${ZETA_BOX_EXPECT_IM:-} ]]; then
        printf 'The golden words were made with ZETA_EM_M=50; unset ZETA_EXPECT_* and ZETA_BOX_EXPECT_*\n' >&2
        exit 2
    fi
    em_m_tag=_m$em_m
fi

rom_bind=()
rom_bind_tag=
case ${ZETA_ROM_BIND:-0} in
    0) ;;
    1)
        if [[ ! -r sim_build/zeta_formal/rom_bind.sv ]]; then
            printf 'Missing sim_build/zeta_formal/rom_bind.sv. Run python3 formal/em_compositional/rom_bind.py first.\n' >&2
            exit 1
        fi
        if ! head -n 20 sim_build/zeta_formal/rom_bind.sv | grep -q '^// rom_bind format 5: '; then
            printf 'sim_build/zeta_formal/rom_bind.sv was written by an older rom_bind.py. Rerun python3 formal/em_compositional/rom_bind.py.\n' >&2
            exit 1
        fi
        # The same check as run.tcl: each .mem file listed in the header must
        # be unchanged. ZETA_ROM_BIND_NO_MD5=1 skips it (for experiments).
        if [[ ${ZETA_ROM_BIND_NO_MD5:-0} != 1 ]]; then
            while read -r _ _ table _ table_md5 _; do
                if command -v md5sum > /dev/null; then
                    now_md5=$(md5sum "$table" | cut -d' ' -f1)
                elif command -v md5 > /dev/null; then
                    now_md5=$(md5 -q "$table")
                else
                    printf 'No md5sum or md5; set ZETA_ROM_BIND_NO_MD5=1 to skip the check\n' >&2
                    exit 1
                fi
                if [[ $now_md5 != "$table_md5" ]]; then
                    printf '%s has changed since rom_bind.sv was written. Rerun python3 formal/em_compositional/rom_bind.py.\n' "$table" >&2
                    exit 1
                fi
            done < <(head -n 20 sim_build/zeta_formal/rom_bind.sv | grep '^// table ')
        fi
        # Every row against the .mem files, so an edit of the generated file
        # is caught too. ZETA_ROM_BIND_NO_VALUE_CHECK=1 skips it.
        if [[ ${ZETA_ROM_BIND_NO_VALUE_CHECK:-0} != 1 ]]; then
            "${ZETA_PYTHON:-python3}" formal/em_compositional/rom_bind.py --check \
                --out sim_build/zeta_formal/rom_bind.sv >&2 || exit 1
        fi
        rom_bind=(-DZETA_ROM_BIND=1)
        rom_bind_tag=_rombind
        ;;
    *) printf 'ZETA_ROM_BIND must be 0 or 1\n' >&2; exit 2 ;;
esac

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
build=$build_root/sim_${sigma}_${t}_${eps_exp}_${sigma_eps_exp}${expect_tag}${box_tag}${cert_tag}${one_tag}${path_tag}${trace_tag}${em_m_tag}${rom_bind_tag}

verilator --binary --assert --timing -Wno-fatal -Wno-lint -Wno-style -Wno-MULTITOP -O2 -j "${ZETA_SIM_JOBS:-4}" \
    "-DZETA_SIGMA_LO=32'h$sigma" "-DZETA_SIGMA_HI=32'h$sigma_hi" \
    "-DZETA_T_LO=32'h$t" "-DZETA_T_HI=32'h$t_hi" \
    ${box[@]+"${box[@]}"} ${cert[@]+"${cert[@]}"} ${one[@]+"${one[@]}"} ${path[@]+"${path[@]}"} ${trace[@]+"${trace[@]}"} \
    ${rom_bind[@]+"${rom_bind[@]}"} \
    "-DZETA_EPS_EXP=$eps_exp" "-DZETA_EPS_FROM_RE_ONEHALF_EXP=$sigma_eps_exp" "-DZETA_EM_M=$em_m" \
    ${expect[@]+"${expect[@]}"} \
    --top tb_point --Mdir "$build" -o sim \
    rtl/common/prim/lzc.sv rtl/common/prim/skid_buffer.sv rtl/arch/generic-sim/mul_tile.sv \
    rtl/common/mp/limb_mul.sv rtl/common/mp/limb_shift.sv rtl/common/mp/limb_addsub.sv \
    rtl/common/mp/mpf_mul.sv rtl/common/mp/mpf_add.sv rtl/common/fx/fx_mul_mod1.sv \
    rtl/common/fn/exp_mpf.sv rtl/common/fn/cexp_turns.sv rtl/common/zeta/npow_s_kernel.sv \
    rtl/common/zeta/euler_maclaurin_top.sv formal/euler_maclaurin/mpf_magnitude.sv \
    $here/e2e/zeta_em_e2e.sv $here/ctrl/em_ctrl_checker.sv $here/ctrl/em_ctrl_top.sv \
    $here/sim/tb_point.sv ${rom_bind[@]+sim_build/zeta_formal/rom_bind.sv} > "$build.log" 2>&1 || { tail -20 "$build.log" >&2; exit 1; }

args=(+verilator+error+limit+1000)
if [[ $# == 3 ]]; then args+=(+verilator+rand+reset+2 "+verilator+seed+$3"); fi
printf 'POINT sigma_raw=0x%s t_raw=0x%s EPS=2^%s sigma_tolerance=2^%s\n' "$sigma" "$t" "$eps_exp" "$sigma_eps_exp"
if [[ -z ${ZETA_SIM_STARTS:-} ]]; then
    status=0
    output=$("$build/sim" "${args[@]}" 2>&1) || status=$?
    printf '%s\n' "$output" | grep -v -e '^- ' -e '^-Info' || true
    if (( status != 0 )); then exit "$status"; fi
    if grep -q '%Error' <<<"$output"; then
        printf 'At least one assertion fired, see the %%Error lines above.\n' >&2
        exit 3
    fi
    exit 0
fi
# One run of the same build per start.
fired=0
while read -r start_sigma start_t extra || [[ -n ${start_sigma:-} ]]; do
    [[ -z ${start_sigma:-} || $start_sigma == \#* ]] && continue
    start_sigma=${start_sigma#0x}
    start_t=${start_t#0x}
    if [[ -n ${extra:-} || ! $start_sigma =~ ^[0-9a-fA-F]{1,8}$ || ! ${start_t:-} =~ ^[0-9a-fA-F]{1,8}$ ]]; then
        printf 'Bad line in %s: expected "<sigma_raw hex> <t_raw hex>"\n' "$ZETA_SIM_STARTS" >&2
        exit 2
    fi
    printf 'START %08x %08x\n' "$((16#$start_sigma))" "$((16#$start_t))"
    status=0
    output=$("$build/sim" "${args[@]}" "+zeta_sigma=$start_sigma" "+zeta_t=$start_t" 2>&1) || status=$?
    printf '%s\n' "$output" | grep -v -e '^- ' -e '^-Info' || true
    if (( status != 0 )); then
        printf 'The run from %s %s stopped with status %s\n' "$start_sigma" "$start_t" "$status" >&2
        exit "$status"
    fi
    if grep -q '%Error' <<<"$output"; then fired=1; fi
done < "$ZETA_SIM_STARTS"
if (( fired )); then
    printf 'At least one assertion fired, see the %%Error lines above.\n' >&2
    exit 3
fi
