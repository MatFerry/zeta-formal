# Copy into zeta/ and source this file in the JasperGold Tcl console.
# Complete Euler-Maclaurin RTL and the three full ROMs must be present.
# Before the first run, also write the bound tables (ZETA_ROM_BIND):
#   python3 formal/em_compositional/rom_bind.py   (after gen_tables.py)
#
# The RH property in SVA form, on the whole legal Q16.16 input domain
# (sigma_raw 1..0xffff, t_raw 0..0x7fffffff, both free):
#
#   ap_small_implies_near_half:
#     out_valid && below_eps |-> |sigma - 1/2| < 2^eps1_exp
#
# below_eps is |zeta| < 2^eps_exp for the RTL result. At eps_exp = eps1_exp =
# -16 the assertion is expected to FAIL: sigma_raw 0x8001, t_raw 0xe227d has
# |zeta| = 1.28e-5 < 2^-16 at one raw step from the line. Set eps1_exp to -15
# for the tolerance at which the listed zero neighbours pass; the full domain
# still has counterexamples next to the zero pair at t = 7005.063/7005.101.
# See "End to end" in formal/em_compositional/README.md.
#
# symmetry = 1 adds the assumption a_symmetry_functional_equation (assume 1):
# requests are confined to sigma >= 1/2 from t = 10 up, which halves the input
# space. It rests on the functional equation, |zeta| at the mirror point
# 1 - sigma being no larger for sigma < 1/2; nothing here proves it. Set it to
# 0 to check both halves.
#
# xi_column = 1 adds a_xi_monotone_column (assume 2): from
# t = 10 up, requests are confined to sigma <= 1/2 + 2^eps1_exp, the first
# column right of the sigma tolerance. It rests on the monotonicity of |xi|
# right of the line, proved in Lean for |t| <= 32768 from the known zeros
# (BoundedH.boundedH; for all t it is equivalent to RH), and on a bound on
# the gamma factor; see "Assume 2: the xi column" in the README. eps_exp is
# then the threshold the run stands for: the proof is made at eps_exp + lift,
# the lift being 1, 2, 3 or 4 for a top height up to t = 96, 1536, 24576 or
# the whole range, and a pass covers the columns it leaves out at 2^eps_exp.
# The column passes next to a zero only if |zeta'| * 2^eps1_exp is about
# 2^(eps_exp + lift) or more, so widen the tolerance with it: eps1_exp = -10
# for eps_exp = -16 over the whole range. With eps1_exp = -16 the column fails
# at the first zero and such rows are only undecided, not counterexamples.
# The job name gets _xi, so its counterexample list is its own.
#
# cex_max > 0 turns on the counterexample loop of run.tcl (ZETA_CEX_LOOP): each
# counterexample found is assumed never to be requested again, written to
# <results>/<job>.cex.tsv, and the property is proved again, up to cex_max
# times. The list is read back at the start, so sourcing this file again
# continues from where the last run stopped; it records eps_exp, eps1_exp,
# symmetry, em_m, cex_radius and the box, and is refused if any of them has
# changed. cex_radius > 0 skips the square of that many raw steps around each
# one, which gives about one per zero instead of all.
#
# <job>.tsv and <job>.csv are written before any exclusion: every property on
# a first run; on a continued run every property but the assertion, whose row
# is then not processed. The last status of the assertion, with the
# exclusions in force, is in <job>.final.tsv. There, proven means no trace
# that avoids the listed points (and their squares) fails, on the part of the
# box the assumptions allow: with symmetry = 1 the left half from t = 10 up is
# not checked; with xi_column = 1 the columns right of 1/2 + 2^eps1_exp from
# t = 10 up are not checked and the result stands for 2^eps_exp there, except
# on the rows where an exclusion covers that column. cex means the loop
# stopped early (cex_max reached, or the trace was not read) and more remain. ar_cex means a trace on an abstraction was
# reported and not read. Unprocessed, processing or error means nothing is
# known. Any other status (undetermined) means none was found within the
# bound or time reached. To keep the list elsewhere, set ZETA_CEX_FILE before
# sourcing.
#
# To split the heights over hosts, set the window before sourcing; the job
# name, and so the list file, follows it (here rh_l000e0000_h000effff):
#   set ::env(ZETA_T_LO) 32'h000e0000
#   set ::env(ZETA_T_HI) 32'h000effff
#
# em_m is the number of Bernoulli terms, ZETA_EM_M. Keep 50 for the whole
# domain: the M = 2 error was measured at the first zero only. A request takes
# up to 10,888+ cycles, so expect a bounded result, not an unbounded proof.
apply {{zeta_root} {
    set em_m 50
    set eps_exp -16
    set eps1_exp -16
    set symmetry 1
    set xi_column 0
    set cex_max 10000
    set cex_radius 0
    if {$xi_column ni {0 1}} {
        error "xi_column must be 0 or 1, got '$xi_column'"
    }
    set job rh
    if {$em_m != 50} { append job _m$em_m }
    if {$xi_column} { append job _xi }
    set t_hi 0x7fffffff
    foreach key {ZETA_T_LO ZETA_T_HI} {
        if {[info exists ::env($key)] && $::env($key) ne ""} {
            if {![regexp {^32'h([0-9a-fA-F_]+)$} $::env($key) -> digits]} {
                error "$key must be a 32'h<hex> literal, got '$::env($key)'"
            }
            set digits [string map {_ ""} $digits]
            if {$digits eq "" || [string length $digits] > 8} {
                error "$key must be a 32'h<hex> literal, got '$::env($key)'"
            }
            append job _[string tolower [string index $key 7]][format %08x 0x$digits]
            if {$key eq "ZETA_T_HI"} { set t_hi 0x$digits }
        }
    }
    # Assume 2: the proof threshold is the claim plus the lift for the top height
    # (the harness and run.tcl check the same table).
    set run_eps_exp $eps_exp
    set xi_claim {}
    if {$xi_column} {
        set xi_lift [expr {$t_hi <= 0x00600000 ? 1 : $t_hi <= 0x06000000 ? 2 : $t_hi <= 0x60000000 ? 3 : 4}]
        set run_eps_exp [expr {$eps_exp + $xi_lift}]
        set xi_claim $eps_exp
        if {$eps1_exp <= -16} {
            puts "zeta: run_rh.tcl: xi_column with eps1_exp = $eps1_exp keeps the column one raw step from the line, which fails at the first zero; expect undecided rows (see the header)"
        }
    }
    set point_config [list \
        ZETA_KIND e2e \
        ZETA_JOB $job \
        ZETA_CEX_LOOP $cex_max \
        ZETA_CEX_SKIP_RADIUS [expr {$cex_max > 0 ? $cex_radius : 0}] \
        ZETA_CEX_FILE [expr {$cex_max > 0 && [info exists ::env(ZETA_CEX_FILE)] ? $::env(ZETA_CEX_FILE) : ""}] \
        ZETA_EM_M $em_m \
        ZETA_EPS_EXP $run_eps_exp \
        ZETA_EPS_FROM_RE_ONEHALF_EXP $eps1_exp \
        ZETA_ASSUME_SYMMETRY $symmetry \
        ZETA_ASSUME_XI_COLUMN $xi_column \
        ZETA_XI_CLAIM_EPS_EXP $xi_claim \
        ZETA_CERTIFY_OFFLINE 0 \
        ZETA_SIGN_BOX 0 \
        ZETA_SYMBOLIC_BOX 0 \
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
