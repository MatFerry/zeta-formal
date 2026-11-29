# Start jg from zeta/ and enter source run.tcl in the JasperGold console.
# With no case selected, run the small Euler–Maclaurin dataflow check.
apply {{runner} {
    if {[info exists ::env(ZETA_KIND)] && $::env(ZETA_KIND) ne ""} {
        source $runner
        return
    }

    set defaults {
        ZETA_KIND dataflow ZETA_JOB dataflow_small
        ZETA_DF_N_BOUND 2 ZETA_DF_M_BOUND 2
    }
    set saved {}
    foreach {name value} $defaults {
        if {[info exists ::env($name)]} {
            dict set saved $name $::env($name)
        }
        set ::env($name) $value
    }
    set code [catch {source $runner} message options]
    foreach {name value} $defaults {
        unset -nocomplain ::env($name)
    }
    dict for {name value} $saved {
        set ::env($name) $value
    }
    if {$code != 0} {
        return -options $options $message
    }
}} [file join [file dirname [file normalize [info script]]] formal em_compositional run.tcl]
