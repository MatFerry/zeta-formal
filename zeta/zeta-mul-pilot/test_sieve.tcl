# Mock only. Use tclsh zeta-mul-pilot/test_sieve.tcl from the inner zeta/ directory.
if {![string match "tclsh*" [file tail [info nameofexecutable]]]} {error "Use tclsh only"}
# Load just the original helper definitions. Do not source the Jasper runner.
set f [open formal/em_compositional/run.tcl r]
set original [read $f]
close $f
foreach name {zeta_cex_target zeta_cex_exclude zeta_property_field zeta_cex_reject} {
    set start [string first "proc $name " $original]
    set end [string first "\n\}" $original $start]
    if {$start < 0 || $end < $start} {error "Missing $name"}
    eval [string range $original $start [expr {$end+1}]]
}
set target zeta_em_e2e.small_result.ap_small_implies_near_half
proc get_property_list {} {return [list $::target]}
proc get_property_info {args} {return [list status $::verdict]}
proc zeta_cex_read {target} {return {32767 926334}}
proc assume {args} {lappend ::exclusions [lindex $args end]}
proc prove {args} {
    if {$args ne [list -property $::target -time_limit 3600s]} {error "unexpected target $args"}
    incr ::proofs
}
source zeta-mul-pilot/sieve.tcl
set dir [string trim [exec mktemp -d /tmp/zeta-sieve-XXXXXXXX 2>@1]]
set ::zeta_sieve::directory $dir
set verdict cex
set exclusions {}
set proofs 0
sieve_next 0x00008001 0x000e227d
sieve_next
if {[lindex $exclusions 0] ne {!(accepted && sigma_input == 32'h00008001 && t_input == 32'h000e227d)}} {error "bad exclusion"}
if {[lindex $exclusions 1] ne {!(accepted && sigma_input == 32'h00007fff && t_input == 32'h000e227e)}} {error "bad automatic exclusion"}
if {![catch {sieve_next 0x8000 0xe227d}]} {error "accepted exact half"}
set ::zeta_cex_context [dict create limits {1 65535 0xe227c 0xe227e -16 1 1} \
    settings {# settings: eps_exp=-15 eps1_exp=-16 symmetry=1 em_m=50 radius=0 sigma=0x00000001..0x0000ffff t=0x000e227c..0x000e227e rom=abc assume_mul=1 reset_zero=0 xi_column=1 claim_eps_exp=-16}]
foreach {x y} {0x7fff 0xe227d 0x8002 0xe227d 0x8001 0xe227f} {
    if {![catch {sieve_next $x $y} msg] || ![string match "Ineligible witness*" $msg]} {
        error "accepted out-of-domain pair $x $y"
    }
}
sieve_next 0x8001 0xe227c
set f [open [lindex [glob $dir/00008001_000e227c-*.json] 0] r]
set record [read $f]
close $f
if {![regexp {"mathematical_strict_proxy": "counterexample"} $record] ||
    ![regexp {"mathematical_claim_proxy": "holds_at_point"} $record]} {
    error "mixed raised and original thresholds"
}
unset ::zeta_cex_context
set verdict ar_cex
if {![catch {sieve_next}]} {error "accepted abstract CEX"}
set verdict cex
set ::env(ZETA_PYTHON) /missing/python
if {![catch {sieve_next}]} {error "accepted failed numerical check"}
set target mul_pilot.ap_mul_first_certificate
if {![catch {sieve_next}]} {error "unexpected pilot target"}
if {$proofs != 3 || [llength $exclusions] != 3 || [llength [glob $dir/*.json]] != 3} {
    error "unexpected number of applied exclusions or records"
}
file delete -force $dir
puts "PASS three reviewed exclusions, separate xi thresholds, domain checks and error handling."
