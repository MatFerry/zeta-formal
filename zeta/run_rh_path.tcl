# Copy into zeta/ and source this file in the JasperGold Tcl console.
# Complete Euler-Maclaurin RTL and the three full ROMs must be present.
# Before the first run, also write the bound tables (ZETA_ROM_BIND):
#   python3 formal/em_compositional/rom_bind.py   (after gen_tables.py)
#
# The RH path environment (ZETA_RH_PATH, the "RH path" block at the end of
# formal/em_compositional/e2e/zeta_em_e2e.sv). The start point is free in a
# box around one candidate zero. From it the harness walks a Newton path: it
# asks for zeta at the point and one sigma step to the right, and moves by
# the rounded quotient zeta / (difference). The properties:
#
#   ap_path_ends_on_line    a start that is a counterexample of the RH property
#                           (|zeta| < 2^eps_exp off the line) ends on the line
#   ap_path_one_candidate   and on the one height t_cand
#   ap_path_not_lost        the heuristic does not give up on such a start
#   ap_path_descends        a path that moved ends on a smaller |zeta|
#   cp_path_start_cex, cp_path_cex_on_line, cp_path_done, cp_path_moved,
#   cp_path_converged, cp_path_lost
#
# The run has content only when cp_path_start_cex is covered: the three
# assertions about a counterexample start hold trivially when the box holds
# none (a zero with a large slope). Raise radius_exp by one then. With the
# settings below (first zero) every cover is expected except cp_path_lost:
# every start in the box is within about 12 raw steps of a simple zero.
# cp_path_converged is reached from the candidate itself, whose move is zero.
#
# Settings below. t_cand is the candidate height in raw Q16.16 (the grid point
# next to the zero; 0xe227d is the first zero, t = 14.134720). radius_exp sets
# the size of the start set: counterexamples up to about 2^radius_exp raw
# steps from the zero at a typical slope. path_steps is the number of moves:
# 1 gives three requests (point, probe, candidate), and each further move two
# more. One move is a first-order step: its error grows with the square of the
# distance and with zeta''/zeta', so it is enough at the first zero (all 156
# off-line starts within 6 raw steps end on the candidate in Verilator), but at
# a close pair of zeros or with a wider box it can stop one step off the
# candidate. Use 2 or more there; the later moves correct the first and the
# last probe confirms the stop (cp_path_converged).
#
# The heuristics change with the height:
#   - eps_exp grows with t, because |zeta'| at the zeros does (medians in a
#     240-zero sample: about 1.6 below t = 70, 4 to 9 from t = 3,000 up), so a
#     fixed epsilon would shrink the set of counterexamples around each zero;
#   - the harness limits a move to a quarter of the mean zero spacing at the
#     height it is on, and gives the path up (path_lost) beyond that.
# Both are rules of thumb. A failure of ap_path_not_lost,
# ap_path_one_candidate or ap_path_ends_on_line first means the rule, or one
# move, was not enough at that height (close pairs of zeros are the known
# case), not that a zero is off the line.
#
# The box is 2^(radius_exp + slope_bits + 1) raw steps each way. It holds the
# whole set of counterexamples only when |zeta'| at the zero is about 0.5 or
# more; at a zero with a smaller slope the set is wider than the box and a
# passing run says nothing about the part outside.
#
# em_m is ZETA_EM_M. 2 was checked against 50 at the first zero only; use 50
# elsewhere. A request takes 98 + 55*N + 130*M cycles (2,668 here), so a path
# with path_steps = 1 is about 8,000 cycles deep from reset.
apply {{zeta_root} {
    set t_cand 0xe227d
    set radius_exp 1
    set path_steps 1
    set em_m 2

    set t_int [expr {$t_cand >> 16}]
    set slope_bits [expr {$t_int < 256 ? 1 : $t_int < 4096 ? 2 : 3}]
    set eps_exp [expr {-16 + $radius_exp + $slope_bits}]
    set half_box [expr {1 << ($radius_exp + $slope_bits + 1)}]
    if {$eps_exp > -10} {
        error "radius_exp $radius_exp gives eps_exp $eps_exp; the path needs -10 or less"
    }
    set t_lo [expr {max(0, $t_cand - $half_box)}]
    set t_hi [expr {min(0x7fffffff, $t_cand + $half_box)}]
    set point_config [list \
        ZETA_KIND e2e \
        ZETA_JOB [format "rh_path_t%08x_r%d_s%d%s" $t_cand $radius_exp $path_steps \
                      [expr {$em_m == 50 ? "" : "_m$em_m"}]] \
        ZETA_RH_PATH 1 \
        ZETA_PATH_STEPS $path_steps \
        ZETA_PATH_CANDIDATE_T [format "32'h%08x" $t_cand] \
        ZETA_EM_M $em_m \
        ZETA_EPS_EXP $eps_exp \
        ZETA_EPS_FROM_RE_ONEHALF_EXP -16 \
        ZETA_SIGMA_LO [format "32'h%08x" [expr {0x8000 - $half_box}]] \
        ZETA_SIGMA_HI [format "32'h%08x" [expr {0x8000 + $half_box}]] \
        ZETA_T_LO [format "32'h%08x" $t_lo] \
        ZETA_T_HI [format "32'h%08x" $t_hi] \
        ZETA_CERTIFY_OFFLINE 0 \
        ZETA_SIGN_BOX 0 \
        ZETA_SYMBOLIC_BOX 0 \
        ZETA_SNAPSHOT {} \
        ZETA_ENTRY_ROWS {} \
        ZETA_EXPECT_RE {} \
        ZETA_EXPECT_IM {} \
        ZETA_BOX_EXPECT_RE {} \
        ZETA_BOX_EXPECT_IM {}]
    set point_saved {}
    foreach {key value} $point_config {
        if {[info exists ::env($key)]} {
            dict set point_saved $key $::env($key)
        }
        set ::env($key) $value
    }
    set point_dir [pwd]
    catch {source [file join $zeta_root formal em_compositional run.tcl]} point_message point_options
    foreach {key value} $point_config { unset -nocomplain ::env($key) }
    dict for {key value} $point_saved { set ::env($key) $value }
    cd $point_dir
    return -options $point_options $point_message
}} [file dirname [file normalize [info script]]]
