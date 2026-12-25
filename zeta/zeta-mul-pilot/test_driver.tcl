# Run with tclsh only, from the inner zeta/. No commercial tool is called.
# Keep scratch reports separate from any user's actual proof directory.
if {[file tail [info nameofexecutable]] ni {tclsh tclsh8.5 tclsh8.6 tclsh9.0}} {
    error "Use plain tclsh for this mock test"
}
set pilot [file dirname [file normalize [info script]]]
set root [pwd]
if {![file isdirectory formal/em_compositional]} {error "Start in inner zeta/"}
set scratch [string trim [exec mktemp -d /tmp/mul-tcl-XXXXXXXX 2>@1]]
cd $scratch
file mkdir sim_build
foreach path {formal rtl sim_build/zeta_formal} {
    file link -symbolic $path [file join $root $path]
}
unset -nocomplain ::env(ZETA_PROOFGRID_TCL)
rename clock saved_clock
proc clock {args} {
    if {$args eq "clk"} {return}
    return [saved_clock {*}$args]
}
proc check {test} {if {![uplevel 1 [list expr $test]]} {error "FAILED $test"}}
proc clear {arg} {check {$arg eq "-all"}; set ::nets {}; set ::props {}}
proc stopat {path} {lappend ::nets $path}
proc elaborate {args} {}
proc reset {args} {}
proc get_property_list {} {return $::props}
proc get_property_info {flag p opt key} {return [list $key mock]}
proc report {args} {}
proc prove {opt targets flag budget} {
    check {$opt eq "-property" && $flag eq "-time_limit" && $budget in {300s 3600s}}
    set ::selected [llength $targets]
}
proc analyze {args} {
    foreach name {rom_covers_request result_has_request flags_clear result_normalized inv_np2_loaded bern_loaded entries_loaded} {lappend ::props mul_pilot.e2e.ap_$name}
    foreach name {timing first_certificate} {lappend ::props mul_pilot.ap_mul_$name}
    lappend ::props mul_pilot.cp_mul_deadline
    foreach name {ap_offline_request_legal ap_offline_single_result ap_offline_completes ap_offline_rtl_enclosure ap_offline_excludes_zero cp_offline_result} {
        lappend ::props mul_pilot.e2e.offline_certificate.$name
    }
    foreach name {slnn phase mulk kln2 horner z zre zim tc_re ts_im tc_im ts_re kernel outer} {
        set prefix mul_pilot.lookup_$name
        lappend ::props $prefix.ap_mul_$name\_hit $prefix.cp_mul_$name $prefix.ap_mul_$name\_hit:precondition1
        if {$name in {kernel outer}} {
            set group MANT
            lappend ::props $prefix.ap_mul_$name\_valid
        } elseif {$name in {z zre zim tc_re ts_im tc_im ts_re}} {
            set group CEXP
        } else {set group GUARDED}
        if {$name in {horner zre zim} && ("+define+MUL_WINDOWS=1" in $args || "+define+MUL_REAL=1" in $args)} {
            lappend ::props $prefix.ap_window_${name}_fit $prefix.cp_window_${name}_use
            if {"+define+MUL_REAL=1" in $args} {
                lappend ::props $prefix.ap_window_${name}_bound
            } else {
                lappend ::props $prefix.a_window_${name}_bound
            }
        }
        if {"+define+MUL_REAL=1" in $args} {lappend ::props $prefix.ap_mul_$name\_product}
        if {"+define+MUL_GUARDED=1" in $args || "+define+MUL_$group=1" in $args} {
            lappend ::props $prefix.a_mul_$name
        }
    }
}
source [file join $pilot run_mul_pilot.tcl]
mul_open
check {$::mulpilot::mode eq "guarded" && [llength [lsort -unique $::nets]] == 14}
check {[catch {mul_open typo}]}
check {[catch {mul_prove first}]}
foreach {mode count} {real 0 free 14 mant 2 mant_cexp 9 guarded 14 windows 3} {
    mul_open $mode
    check {[llength [lsort -unique $::nets]] == $count}
    check {[catch {mul_prove first bogus}]}
    foreach {stage length} {deadline 1 protocol 7 timing 1 first 1 monitors 30 certificate 6 enclosure 1 products 14 windows 6 bounds 3} {
        if {($stage in {products bounds} && $mode ne "real") || ($stage eq "windows" && $mode ni {real windows})} {
            check {[catch {mul_prove $stage}]}
            continue
        }
        set ::selected -1
        mul_prove $stage [expr {$stage eq "first" ? "3600s" : "300s"}]
        check {$::selected == $length}
    }
    mul_save
    check {[file size [file join $::mulpilot::out 001-ready.tsv]] > 0}
    check {[catch {mul_open typo}]}
    check {[catch {mul_prove first}]}
    puts "PASS mock $mode, $count stopats. Stage selection, exceptions, snapshots and real ROM preflight checked."
}
cd $root
# The only files directly under scratch are the test links and our output.
foreach path {formal rtl sim_build/zeta_formal} {file delete [file join $scratch $path]}
file delete -force $scratch
