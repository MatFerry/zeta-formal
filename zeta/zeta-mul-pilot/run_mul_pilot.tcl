# Source from the inner zeta/ in the JasperGold GUI. Sourcing only defines commands.
#   source zeta-mul-pilot/run_mul_pilot.tcl
# Save open work first. Each mul_open calls clear -all after preflight.
#   mul_open real
#   mul_prove first 3600s
#   mul_open
#   mul_prove first 3600s
# Without a mode, mul_open selects guarded with all 14 product contracts.
# Additional diagnostics after the comparison:
#   mul_prove protocol 300s
#   mul_prove deadline 300s
#   mul_prove timing 300s
#   mul_prove monitors 900s
#   mul_prove certificate 900s
# Separate, uncut producer checks after saving results:
#   mul_open real
#   mul_prove products 900s
namespace eval ::mulpilot {
    variable here [file dirname [file normalize [info script]]]
    variable mode ""
    variable serial 0
}
# Jasper also has a "clock" command for design constraints.
proc ::mulpilot::stamp {unit} {
    set native ::tcl::clock::$unit
    if {[llength [info commands $native]]} {return [$native]}
    return [clock $unit]
}
proc ::mulpilot::field {p key} {
    if {[catch {get_property_info -property $p -list $key} val] &&
        [catch {get_property_info $p -list $key} val]} {return "?"}
    if {![catch {llength $val} n] && $n == 2 && [lindex $val 0] eq $key} {
        set val [lindex $val 1]
    }
    return [string map [list "\t" " " "\n" " "] $val]
}
proc ::mulpilot::note {line} {
    variable out
    set f [open [file join $out events.tsv] a]
    puts $f "[::mulpilot::stamp seconds]\t$line"
    close $f
    puts "mul pilot: $line"
}
proc mul_open {{mode guarded}} {
    set ::mulpilot::mode ""
    set here $::mulpilot::here
    if {$mode ni {real free mant mant_cexp guarded windows}} {error "mul_open real|free|mant|mant_cexp|guarded|windows"}
    if {![file isfile formal/em_compositional/jg.f]} {error "Start in the inner zeta/ directory"}
    set py python3
    if {[info exists ::env(ZETA_PYTHON)] && $::env(ZETA_PYTHON) ne ""} {set py $::env(ZETA_PYTHON)}
    set hook ""
    if {[info exists ::env(ZETA_PROOFGRID_TCL)] && $::env(ZETA_PROOFGRID_TCL) ne ""} {
        set hook [file normalize $::env(ZETA_PROOFGRID_TCL)]
        if {![file isfile $hook]} {error "Missing ProofGrid file: $hook"}
    }
    foreach {key want} {ZETA_ROM_BIND 1 ZETA_ROM_BIND_NO_MD5 0 ZETA_ROM_BIND_NO_VALUE_CHECK 0} {
        if {[info exists ::env($key)] && $::env($key) ni [list "" $want]} {
            error "This comparison requires $key=$want. Unset the override."
        }
    }
    source formal/em_compositional/rom_bind.tcl
    set rom [zeta_rom_bind_args]
    if {[llength $rom] != 2} {error "Expected checked bound ROMs"}
    set preflight [exec $py -B [file join $here build_pilot.py] --check 2>@1]
    set sources [exec $py -B [file join $here source_id.py] --check 2>@1]
    set out [file normalize [file join sim_build zeta_compositional mul-$mode-[pid]-[::mulpilot::stamp clicks]]]
    if {[file exists $out]} {error "Results path exists: $out"}
    file mkdir $out
    set f [open [file join $out inputs.txt] w]
    puts $f $preflight
    puts $f $sources
    puts $f "mode $mode, host [info hostname], PID [pid], site $hook"
    foreach file [list $hook [file join $here run_mul_pilot.tcl] [file join $here mul_prefix.sv] [file join $here build_pilot.py]] {
        if {$file ne ""} {puts $f "$file [zeta_md5 $file]"}
    }
    close $f
    zeta_rom_bind_record $out mul
    set ::mulpilot::out $out
    set ::mulpilot::mode ""
    set ::mulpilot::serial 0
    puts "Mul pilot files in $out"
    ::mulpilot::note "elaborating\t$mode"
    set defines [list +define+ZETA_EM_M=2 [lindex $rom 0]]
    if {$mode in {mant mant_cexp}} {lappend defines +define+MUL_MANT=1}
    if {$mode eq "mant_cexp"} {lappend defines +define+MUL_CEXP=1}
    if {$mode eq "windows"} {lappend defines +define+MUL_WINDOWS=1}
    if {$mode eq "real"} {lappend defines +define+MUL_REAL=1}
    if {$mode eq "guarded"} {lappend defines +define+MUL_GUARDED=1}
    clear -all
    analyze -sv12 {*}$defines -f formal/em_compositional/jg.f \
        formal/em_compositional/e2e/zeta_em_e2e.sv [lindex $rom 1] [file join $here mul_prefix.sv] [file join $here mul_pilot.sv]
    elaborate -top mul_pilot -disable_auto_bbox
    clock clk
    reset -expression {!rst_n}
    set cuts {}
    if {$mode eq "windows"} {lappend cuts u_npow.u_exp.p_horner u_npow.u_cexp.p_zre u_npow.u_cexp.p_zim}
    if {$mode ni {real windows}} {lappend cuts u_npow.u_mul.p u_mul.p}
    if {$mode in {free mant_cexp guarded}} {
        lappend cuts u_npow.u_cexp.p_z u_npow.u_cexp.p_zre u_npow.u_cexp.p_zim \
            u_npow.u_cexp.p_tc_re u_npow.u_cexp.p_ts_im \
            u_npow.u_cexp.p_tc_im u_npow.u_cexp.p_ts_re
    }
    if {$mode in {free guarded}} {
        lappend cuts u_npow.p_slnn u_npow.u_phase.product \
            u_npow.u_exp.p_mulk u_npow.u_exp.p_kln2 u_npow.u_exp.p_horner
    }
    foreach net $cuts {
        stopat e2e.dut.$net
        ::mulpilot::note "cut\te2e.dut.$net"
    }
    if {$hook ne ""} {uplevel #0 [list source $hook]}
    set n [llength [lsearch -all -regexp [get_property_list] {(^|\.)a_(mul|window)_[A-Za-z0-9_]+$}]]
    if {$n != ($mode eq "free" ? 0 : [llength $cuts])} {
        error "Unexpected product assumption count $n. Inspect get_property_list before proving."
    }
    set ::mulpilot::mode $mode
    mul_save ready
    ::mulpilot::note "ready\t$mode\t$n product assumptions"
}
proc mul_save {{tag manual}} {
    if {![regexp {^[A-Za-z0-9_]+$} $tag] || $::mulpilot::mode eq ""} {
        error "Use mul_open first and a simple report tag"
    }
    set base [file join $::mulpilot::out [format "%03d-%s" [incr ::mulpilot::serial] $tag]]
    set f [open $base.tsv w]
    foreach p [get_property_list] {
        set row [list $::mulpilot::mode $p]
        foreach key {type status min_length time} {lappend row [::mulpilot::field $p $key]}
        puts $f [join $row "\t"]
    }
    close $f
    if {[catch {report -csv -include_type -file $base.csv -force} why]} {
        puts "CSV unavailable: $why"
    }
    puts "Saved $base.tsv. Save the Jasper log and worker RSS separately."
}
proc mul_prove {stage {budget 300s}} {
    if {$::mulpilot::mode eq ""} {error "Run mul_open real|free|mant|mant_cexp|guarded|windows first"}
    if {![regexp {^[1-9][0-9]*[smh]$} $budget]} {error "Use a time budget such as 300s"}
    switch -- $stage {
        deadline    {set re {^cp_mul_deadline$}; set count 1}
        protocol    {set re {^ap_(rom_covers_request|result_has_request|flags_clear|result_normalized|inv_np2_loaded|bern_loaded|entries_loaded)$}; set count 7}
        windows     {set re {^(ap_window_.*_fit|cp_window_.*_use)$}; set count 6}
        bounds      {set re {^ap_window_.*_bound$}; set count 3}
        timing      {set re {^ap_mul_timing$}; set count 1}
        first       {set re {^ap_mul_first_certificate$}; set count 1}
        monitors    {set re {^(ap_mul_.*_(hit|valid)|cp_mul_(?!deadline$).+)$}; set count 30}
        products    {set re {^ap_mul_.*_product$}; set count 14}
        enclosure   {set re {^ap_offline_rtl_enclosure$}; set count 1}
        certificate {set re {^(ap_offline_(request_legal|single_result|completes|rtl_enclosure|excludes_zero)|cp_offline_result)$}; set count 6}
        default     {error "Choose deadline, protocol, windows, bounds (real only), timing, first, monitors, products (real only), enclosure or certificate"}
    }
    set targets {}
    foreach p [get_property_list] {
        set short [lindex [split $p .] end]
        if {[string first ":" $short] < 0 && [regexp $re $short]} {lappend targets $p}
    }
    if {[llength $targets] != $count} {error "Expected $count $stage goals. Found: $targets"}
    ::mulpilot::note "begin\t$stage\t$budget\t$targets"
    set code [catch {prove -property $targets -time_limit $budget} result options]
    ::mulpilot::note "returned\t$stage\ttcl_code=$code"
    if {[catch {mul_save $stage} why]} {puts "TSV not saved: $why"}
    if {[catch {report} why]} {puts "Native report not available: $why"}
    return -options $options $result
}
puts "Ready. Use mul_open real|mant|mant_cexp|guarded|windows|free (free is diagnostic only)."
