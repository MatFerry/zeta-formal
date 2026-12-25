# Start jg from zeta/ and source this file in the JasperGold console.
namespace eval ::zeta_gui {}
set ::zeta_gui::runner [file join [file dirname [file normalize [info script]]] \
    formal em_compositional run.tcl]

proc zeta_run {task {kind ""}} {
    set settings {}
    switch -- $task {
        rtl {
            if {$kind ne ""} {
                if {$kind eq "theorem"} { error "Use zeta_run theorem" }
                set settings [list ZETA_KIND $kind ZETA_JOB $kind]
            } elseif {![info exists ::env(ZETA_KIND)] || $::env(ZETA_KIND) eq ""} {
                set settings {
                    ZETA_KIND dataflow ZETA_JOB dataflow_small
                    ZETA_DF_N_BOUND 2 ZETA_DF_M_BOUND 2
                }
            } elseif {$::env(ZETA_KIND) eq "theorem"} {
                error "Use zeta_run theorem"
            }
        }
        theorem {
            if {$kind ne ""} { error "Usage: zeta_run theorem" }
            set settings {ZETA_KIND theorem ZETA_JOB grid_theorem}
        }
        default {
            error "Usage: zeta_run rtl ?kind? or zeta_run theorem"
        }
    }
    set saved {}
    foreach {name value} $settings {
        if {[info exists ::env($name)]} {
            dict set saved $name $::env($name)
        }
        set ::env($name) $value
    }
    set caller_dir [pwd]
    catch {source $::zeta_gui::runner} message options
    foreach {name value} $settings {
        unset -nocomplain ::env($name)
    }
    dict for {name value} $saved {
        set ::env($name) $value
    }
    cd $caller_dir
    return -options $options $message
}

puts "Zeta GUI commands: zeta_run rtl ?kind?   or   zeta_run theorem"
