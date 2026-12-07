# From zeta/ in the JasperGold Tcl console: source run_assume_theorem.tcl
# The fixed request and the multiplier contracts are in run_assume_theorem.sv.
# Before the first run, also write the bound tables (ZETA_ROM_BIND):
#   python3 formal/em_compositional/rom_bind.py   (after gen_tables.py)
apply {{zeta_root} {
    set settings {
        ZETA_PROOFGRID_TCL ""
        ZETA_RESULTS_DIR ""
        ZETA_ELABORATE_OPTIONS ""
        ZETA_MAX_TRACE_LENGTH ""
        ZETA_ENGINE_MODE ""
        ZETA_PROVE_TIME_LIMIT ""
    }
    foreach {key default} $settings {
        set config($key) $default
        if {[info exists ::env($key)]} { set config($key) $::env($key) }
    }
    set proofgrid $config(ZETA_PROOFGRID_TCL)
    if {$proofgrid ne ""} {
        set proofgrid [file normalize $proofgrid]
        if {![file isfile $proofgrid]} { error "Missing ProofGrid setup $proofgrid" }
    }
    set results_dir $config(ZETA_RESULTS_DIR)
    if {$results_dir eq ""} {
        set results_dir [file join $zeta_root sim_build zeta_compositional results]
    }
    set results_dir [file normalize $results_dir]
    set caller_dir [pwd]
    catch {
        cd $zeta_root
        foreach rom {entries_released inv_np2 bern} {
            if {![file isfile sim_build/zeta_formal/$rom.mem]} {
                error "Missing $rom.mem. Run python3 formal/euler_maclaurin/gen_tables.py from zeta/."
            }
        }
        foreach rom {expln_w64_exp cexp_w64} {
            if {![file isfile rtl/common/fn/tables/$rom.mem]} {
                error "Missing DUT ROM rtl/common/fn/tables/$rom.mem."
            }
        }
        # The bound tables (ZETA_ROM_BIND, default 1): JasperGold on the farm
        # read the initial $readmemh tables as zero. Checked before clear -all,
        # so a missing or stale rom_bind.sv leaves the open session alone.
        source formal/em_compositional/rom_bind.tcl
        # A rom_bind.tcl older than this script (a tree updated file by file)
        # would only fail after the proof, at the record; stop before it.
        foreach zeta_proc {zeta_md5 zeta_rom_bind_args zeta_rom_bind_record} {
            if {[info commands $zeta_proc] eq ""} {
                error "formal/em_compositional/rom_bind.tcl is older than run_assume_theorem.tcl (it has no $zeta_proc). Update it, with the rest of formal/em_compositional/, from the repository."
            }
        }
        set rom_bind_args [zeta_rom_bind_args]
        file mkdir $results_dir
        clear -all
        analyze -sv12 {*}[lrange $rom_bind_args 0 0] -f formal/em_compositional/jg.f \
            formal/em_compositional/e2e/zeta_em_e2e.sv run_assume_theorem.sv {*}[lrange $rom_bind_args 1 1]
        elaborate -top run_assume_theorem -disable_auto_bbox -bbox_m mul_tile \
            {*}$config(ZETA_ELABORATE_OPTIONS)
        clock clk
        reset -expression {!rst_n}
        foreach product {
            u_npow.p_slnn u_npow.u_phase.product
            u_npow.u_exp.p_mulk u_npow.u_exp.p_kln2 u_npow.u_exp.p_horner
            u_npow.u_cexp.p_z u_npow.u_cexp.p_zre u_npow.u_cexp.p_zim
            u_npow.u_cexp.p_tc_re u_npow.u_cexp.p_ts_im
            u_npow.u_cexp.p_tc_im u_npow.u_cexp.p_ts_re
        } {
            stopat e2e.dut.$product
        }
        if {$proofgrid ne ""} { uplevel #0 [list source $proofgrid] }
        if {$config(ZETA_MAX_TRACE_LENGTH) ne ""} {
            set_max_trace_length $config(ZETA_MAX_TRACE_LENGTH)
        }
        if {$config(ZETA_ENGINE_MODE) ne ""} { set_engine_mode $config(ZETA_ENGINE_MODE) }
        set prove_options {}
        if {$config(ZETA_PROVE_TIME_LIMIT) ni {"" none}} {
            set prove_options [list -time_limit $config(ZETA_PROVE_TIME_LIMIT)]
        }
        prove -all {*}$prove_options

        if {[catch {
            set tsv [file join $results_dir assume_theorem.tsv]
            set temporary $tsv.[pid].tmp
            set properties [get_property_list]
            set out [open $temporary w]
            foreach property $properties {
                set row [list assume_theorem $property]
                foreach field {type status min_length time} {
                    if {[catch {get_property_info -property $property -list $field} value] &&
                        [catch {get_property_info $property -list $field} value]} {
                        set value "?"
                    } elseif {![catch {llength $value} length] &&
                              $length == 2 && [lindex $value 0] eq $field} {
                        set value [lindex $value 1]
                    }
                    lappend row [string map [list "\t" " " "\n" " "] $value]
                }
                puts $out [join $row "\t"]
            }
            close $out
            file rename -force $temporary $tsv
        } report_error]} { puts "Could not write the JasperGold TSV report ($report_error)." }
        if {[catch {zeta_rom_bind_record $results_dir assume_theorem} message]} {
            puts "zeta: could not record the tables: $message"
        }
        if {[catch {report} report_error]} { puts "JasperGold report failed ($report_error)." }
        if {[catch {report -csv -include_type -file [file join $results_dir assume_theorem.csv] \
                       -force} report_error]} {
            puts "Could not write the JasperGold CSV report ($report_error)."
        }
    } message options
    cd $caller_dir
    return -options $options $message
}} [file dirname [file normalize [info script]]]
