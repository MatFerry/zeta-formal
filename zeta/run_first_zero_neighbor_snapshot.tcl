# Source this file from zeta/ in the JasperGold Tcl console, like
# run_first_zero_neighbor.tcl, to run the same off-line certificate point from
# a simulated state D cycles before the result instead of from reset.
#
# Before the first run, also write the bound tables (ZETA_ROM_BIND):
#   python3 formal/em_compositional/rom_bind.py   (after gen_tables.py)
#
#   set ::env(ZETA_SNAPSHOT_DEPTH) 200   ;# 20, 200 (default) or 2000
#   set ::env(ZETA_EM_M) 2               ;# 50 (default) or 2: the M the state was simulated with
#   source run_first_zero_neighbor_snapshot.tcl
#
# The states come from a Verilator run of the same point (run_point.sh with
# ZETA_SIM_VCD) through formal/em_compositional/sim/trace_snapshot.py; see the
# "Starting from a simulated state" section of formal/em_compositional/README.md.
# Expect cp_snapshot_result and cp_offline_result at trace length about D, and
# ap_snapshot_matches_sim to hold: a failure means the pinned state and the
# elaborated design disagree.
apply {{zeta_root} {
    set depth 200
    if {[info exists ::env(ZETA_SNAPSHOT_DEPTH)] && $::env(ZETA_SNAPSHOT_DEPTH) ne ""} {
        set depth $::env(ZETA_SNAPSHOT_DEPTH)
    }
    if {$depth ni {20 200 2000}} {
        error "ZETA_SNAPSHOT_DEPTH must be 20, 200 or 2000, got '$depth'"
    }
    set em_m 50
    if {[info exists ::env(ZETA_EM_M)] && $::env(ZETA_EM_M) ne ""} {
        set em_m $::env(ZETA_EM_M)
    }
    if {$em_m ni {50 2}} {
        error "ZETA_EM_M must be 50 or 2 here (the committed snapshots), got '$em_m'"
    }
    set tag [expr {$em_m == 50 ? "" : "_m$em_m"}]
    set point_config [list \
        ZETA_KIND e2e \
        ZETA_JOB offline_cert_R${tag}_snap_d$depth \
        ZETA_SNAPSHOT [file join $zeta_root formal em_compositional e2e snapshots first_zero_neighbor${tag}_d$depth.sv] \
        ZETA_EM_M $em_m \
        ZETA_CERTIFY_OFFLINE 1 \
        ZETA_CERT_ON_LINE 0 \
        ZETA_SIGMA_LO 32'h00008001 \
        ZETA_SIGMA_HI 32'h00008001 \
        ZETA_T_LO 32'h000e227d \
        ZETA_T_HI 32'h000e227d \
        ZETA_CERT_COMPONENT 0 \
        ZETA_CERT_NEGATIVE 0 \
        ZETA_CERT_RTL_LO 87'h0ffff09eb27e78e4adf9d6 \
        ZETA_CERT_RTL_HI 87'h0ffff1843f6964be90fade \
        ZETA_CERT_ERROR 87'h0fffeed398a8a130e7f7cd \
        ZETA_RESET_ZERO 0 \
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
