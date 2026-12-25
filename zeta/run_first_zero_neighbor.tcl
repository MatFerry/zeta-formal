# Copy into zeta/ and source this file in the JasperGold Tcl console.
# Complete Euler–Maclaurin RTL and the three full ROMs must be present.
# Before the first run, also write the bound tables (ZETA_ROM_BIND):
#   python3 formal/em_compositional/rom_bind.py   (after gen_tables.py)
# The exact analytic enclosure is in first-zero-neighbor/certificates.json.
# em_m below is the number of Bernoulli terms, ZETA_EM_M. At 2 the result
# arrives 2,668 cycles after the request instead of 8,908 (Verilator), 1.3e-8
# from the M = 50 value and inside the certificate window. Set it to 50 for
# the earlier run; the job is offline_cert_R at 50 and offline_cert_R_m<M>
# otherwise, so the two do not overwrite each other's results.
apply {{zeta_root} {
    set em_m 2
    set point_config [list \
        ZETA_KIND e2e \
        ZETA_JOB [expr {$em_m == 50 ? "offline_cert_R" : "offline_cert_R_m$em_m"}] \
        ZETA_EM_M $em_m]
    append point_config {
        ZETA_CERTIFY_OFFLINE 1
        ZETA_CERT_ON_LINE 0
        ZETA_SIGMA_LO 32'h00008001
        ZETA_SIGMA_HI 32'h00008001
        ZETA_T_LO 32'h000e227d
        ZETA_T_HI 32'h000e227d
        ZETA_CERT_COMPONENT 0
        ZETA_CERT_NEGATIVE 0
        ZETA_CERT_RTL_LO 87'h0ffff09eb27e78e4adf9d6
        ZETA_CERT_RTL_HI 87'h0ffff1843f6964be90fade
        ZETA_CERT_ERROR 87'h0fffeed398a8a130e7f7cd
        ZETA_SIGN_BOX 0
        ZETA_SYMBOLIC_BOX 0
        ZETA_ENTRY_ROWS {}
        ZETA_EXPECT_RE {}
        ZETA_EXPECT_IM {}
        ZETA_BOX_EXPECT_RE {}
        ZETA_BOX_EXPECT_IM {}
    }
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
