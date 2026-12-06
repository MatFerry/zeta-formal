# Copy into zeta/ and source this file in the JasperGold Tcl console.
# Complete Euler-Maclaurin RTL and the three full ROMs must be present.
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
# em_m is the number of Bernoulli terms, ZETA_EM_M. Keep 50 for the whole
# domain: the M = 2 error was measured at the first zero only. A request takes
# up to 10,888+ cycles, so expect a bounded result, not an unbounded proof.
apply {{zeta_root} {
    set em_m 50
    set eps_exp -16
    set eps1_exp -16
    set point_config [list \
        ZETA_KIND e2e \
        ZETA_JOB [expr {$em_m == 50 ? "rh" : "rh_m$em_m"}] \
        ZETA_EM_M $em_m \
        ZETA_EPS_EXP $eps_exp \
        ZETA_EPS_FROM_RE_ONEHALF_EXP $eps1_exp \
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
