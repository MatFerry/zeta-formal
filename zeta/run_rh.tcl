# Copy into zeta/ and source this file in the JasperGold Tcl console.
# Complete Euler-Maclaurin RTL and the three full ROMs must be present.
# Before the first run, also write the bound tables (ZETA_ROM_BIND):
#   python3 formal/em_compositional/rom_bind.py   (after gen_tables.py)
#
# The near-half test on Q16.16 RTL results. The input domain starts at
# sigma_raw 1..0xffff, t_raw 0..0x7fffffff before the restrictions below.
# From zeta/ in the Jasper GUI, source run_rh.tcl. The default uses all
# compatible symbolic assumptions. Select a comparison before sourcing with
#   set ::env(ZETA_RH_ASSUMPTIONS) analytic
#   all       symmetry, xi column and exact multiplier contracts (rh_xi_mul)
#   analytic  symmetry and xi column with concrete multipliers (rh_xi)
#   symmetry  previous default, symmetry with concrete multipliers (rh)
#   none      both halves with concrete multipliers (rh_full)
# The legal range, checked ROMs and reset policy are the same in all cases.
# Height windows and ProofGrid settings come from the session.
#
#   ap_small_implies_near_half:
#     out_valid && below_eps |-> |sigma - 1/2| < 2^eps1_exp
#
# below_eps tests the RTL magnitude at 2^run_eps_exp. The requested threshold
# and sigma tolerance stay at 2^-16. The xi reduction raises the test threshold
# to 2^-12 for the whole range or 2^-15 for a first-zero window. Even at the
# original threshold the assertion can fail. The pair 0x8001, 0xe227d has
# |zeta| = 1.28e-5 < 2^-16 at one raw step from the line. With xi disabled,
# eps1_exp = -15 passes the listed zero neighbours. The full domain still
# has counterexamples next to the zero pair at t = 7005.063/7005.101.
# See "End to end" in formal/em_compositional/README.md.
#
# symmetry = 1 adds the assumption a_symmetry_functional_equation (assume 1):
# requests are confined to sigma >= 1/2 from t = 10 up, which halves the input
# space. It rests on the functional equation, |zeta| at the mirror point
# 1 - sigma being no larger for sigma < 1/2. Use none to check both halves.
#
# xi_column = 1 adds a_xi_monotone_column (assume 2): from
# t = 10 up, requests are confined to sigma <= 1/2 + 2^eps1_exp, the first
# column right of the sigma tolerance. It rests on the monotonicity of |xi|
# right of the line, proved in Lean for |t| <= 32768 from the known zeros
# (BoundedH.boundedH; for all t it is equivalent to RH), and on a bound on
# the gamma factor. Jasper checks the retained RTL points at eps_exp + lift.
# The lift is 1, 2, 3 or 4 for a top height up to t = 96, 1536, 24576 or
# the whole range. Extending a pass to omitted RTL points at 2^eps_exp
# requires a separate uniform RTL error bound on both sides of the comparison.
# See "Assume 2: the xi column" in the README for the required error budget.
# The column passes next to a zero only if |zeta'| * 2^eps1_exp is about
# 2^(eps_exp + lift) or more, so widen the tolerance with it: eps1_exp = -10
# for eps_exp = -16 over the whole range. That changes the sigma property.
# The default keeps eps1_exp = -16 even though the first zero fails the test.
# A failure at the raised threshold alone leaves that row undecided at the
# original threshold. Recheck the row with the none profile.
#
# assume_mul = 1 binds run_assume_theorem.sv to the symbolic top. It grants
# the delayed tile and twelve combinational products. Lean's schoolbook_mod
# proves the limb identity. Wiring, tile implementation and latency still
# need separate evidence. Never reuse the fixed pilot's lookup values here.
#
# cex_max > 0 turns on the counterexample loop of run.tcl (ZETA_CEX_LOOP): each
# counterexample found is assumed never to be requested again, written to
# <results>/<job>.cex.tsv, and the property is proved again, up to cex_max
# times. The list is read back at the start, so sourcing this file again
# continues from where the last run stopped. The list records the thresholds,
# assumptions, M, ROM identity, radius and box. A mismatch stops the run.
# cex_radius > 0 skips the square of that many raw steps around each
# one, which gives about one per zero instead of all.
#
# <job>.tsv and <job>.csv are written before any exclusion: every property on
# a first run; on a continued run every property but the assertion, whose row
# is then not processed. The last status of the assertion, with the
# exclusions in force, is in <job>.final.tsv. There, proven means no trace
# that avoids the listed points (and their squares) fails, on the part of the
# box the assumptions allow. From t = 10 up, symmetry = 1 omits the left half
# and xi_column = 1 omits the columns right of 1/2 + 2^eps1_exp. A row where
# an exclusion covers the boundary column remains undecided. The last two
# fields record the progress assertions before exclusions and the list md5.
# Check both before using the list as exhaustive. cex means the loop
# stopped early (cex_max reached, or the trace was not read) and more remain. ar_cex means a trace on an abstraction was
# reported and not read. Unprocessed, processing or error means nothing is
# known. Any other status (undetermined) means none was found within the
# bound or time reached. To keep the list elsewhere, set ZETA_CEX_FILE before
# sourcing.
#
# To select a height window in one session, set it before sourcing. The job
# name, and so the list file, follows it (here rh_xi_mul_l000e0000_h000effff):
#   set ::env(ZETA_T_LO) 32'h000e0000
#   set ::env(ZETA_T_HI) 32'h000effff
#
# em_m is the number of Bernoulli terms, ZETA_EM_M. Keep 50 for the whole
# domain. At 0x8005 / 0xe227e, M = 2 and M = 50 disagree on the 2^-14
# threshold. Full-mode latency is 98 + 55*N + 130*M cycles per request.
apply {{zeta_root} {
    set em_m 50
    set eps_exp -16
    set eps1_exp -16
    set profile all
    if {[info exists ::env(ZETA_RH_ASSUMPTIONS)] && $::env(ZETA_RH_ASSUMPTIONS) ne ""} {
        set profile $::env(ZETA_RH_ASSUMPTIONS)
    }
    if {$profile ni {all analytic symmetry none}} {
        error "ZETA_RH_ASSUMPTIONS must be all, analytic, symmetry or none, got '$profile'"
    }
    set symmetry [expr {$profile ne "none"}]
    set xi_column [expr {$profile in {all analytic}}]
    set assume_mul [expr {$profile eq "all"}]
    set cex_max 10000
    set cex_radius 0
    set job rh
    if {$em_m != 50} { append job _m$em_m }
    if {!$symmetry} { append job _full }
    if {$xi_column} { append job _xi }
    if {$assume_mul} { append job _mul }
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
    puts "zeta: $job profile=$profile symmetry=$symmetry xi_column=$xi_column assume_mul=$assume_mul claim=2^$eps_exp test=2^$run_eps_exp sigma_tolerance=2^$eps1_exp"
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
        ZETA_SIGMA_LO 32'h00000001 \
        ZETA_SIGMA_HI 32'h0000ffff \
        ZETA_ASSUME_MUL $assume_mul \
        ZETA_RESET_ZERO 0 \
        ZETA_ELABORATE_OPTIONS {} \
        ZETA_ROM_BIND 1 \
        ZETA_ROM_BIND_NO_MD5 0 \
        ZETA_ROM_BIND_NO_VALUE_CHECK 0 \
        ZETA_SNAPSHOT {} \
        ZETA_RH_PATH 0 \
        ZETA_PATH_STEPS {} \
        ZETA_PATH_CANDIDATE_T {} \
        ZETA_PATH_PLAN {} \
        ZETA_CERTIFY_OFFLINE 0 \
        ZETA_CERT_ON_LINE 0 \
        ZETA_CERT_COMPONENT {} \
        ZETA_CERT_NEGATIVE {} \
        ZETA_CERT_RTL_LO {} \
        ZETA_CERT_RTL_HI {} \
        ZETA_CERT_ERROR {} \
        ZETA_SIGN_BOX 0 \
        ZETA_SYMBOLIC_BOX 0 \
        ZETA_ENTRY_ROWS {} \
        ZETA_EXPECT_RE {} \
        ZETA_EXPECT_IM {} \
        ZETA_EXPECT_EM_M {} \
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
