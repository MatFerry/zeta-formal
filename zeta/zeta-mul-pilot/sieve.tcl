# Source in a loaded symbolic zeta_em_e2e session after saving the current CEX.
# No clear, no elaboration, no proof on source. Prefer the active run's settings.
namespace eval ::zeta_sieve {
    variable here [file dirname [file normalize [info script]]]
    # Fallback for older runners without ::zeta_cex_context.
    variable eps_exp -16
    variable sigma_exp -16
    variable budget 3600s
    variable directory [file normalize sim_build/zeta_compositional/sieve-review]
}

proc sieve_next {args} {
    if {[llength $args] ni {0 2}} {error "Use sieve_next or sieve_next 0xSIGMA 0xT"}
    foreach cmd {zeta_cex_target zeta_property_field zeta_cex_exclude} {
        if {![llength [info commands $cmd]]} {error "Load the original symbolic e2e run first"}
    }
    set target [zeta_cex_target]
    set state [string tolower [string trim [zeta_property_field $target status]]]
    if {$state ne "cex"} {error "Expected a concrete CEX on $target, got '$state'. Nothing excluded."}
    if {![regexp {^[1-9][0-9]*[smh]$} $::zeta_sieve::budget]} {error "Use a budget such as 3600s"}
    if {[llength $args]} {
        foreach word $args {
            if {![regexp {^0x[0-9a-fA-F]{1,8}$} $word]} {error "Expected hexadecimal Q16.16 words"}
        }
        lassign $args x y
        puts "Using manually supplied witness. Check against the failing accepted transaction."
    } else {
        lassign [zeta_cex_read $target] x y
    }
    if {$x < 1 || $x >= 65536 || $y < 0 || $y >= 0x80000000 || $x == 32768} {
        error "Expected a legal off-line point. Nothing excluded."
    }
    set settings ""
    set exponents [list --eps-exp $::zeta_sieve::eps_exp --sigma-exp $::zeta_sieve::sigma_exp]
    if {[info exists ::zeta_cex_context]} {
        set reason [zeta_cex_reject $x $y [dict get $::zeta_cex_context limits]]
        if {$reason ne ""} {error "Ineligible witness: $reason. Nothing excluded."}
        set settings [dict get $::zeta_cex_context settings]
        set exponents {}
    } else {
        puts "No launcher settings. Using manual thresholds: $exponents"
    }
    set tag [format "%08x_%08x" $x $y]
    set py python3
    if {[file executable .venv/bin/python]} {set py [file normalize .venv/bin/python]}
    if {[info exists ::env(ZETA_PYTHON)] && $::env(ZETA_PYTHON) ne ""} {set py $::env(ZETA_PYTHON)}
    file mkdir $::zeta_sieve::directory
    set seq 0
    while {1} {
        set base [file join $::zeta_sieve::directory $tag-[pid]-[incr seq]]
        if {![file exists $base.tsv] && ![file exists $base.json]} break
    }
    set f [open $base.tsv {WRONLY CREAT EXCL}]
    if {$settings ne ""} {puts $f $settings}
    puts $f [format "0x%08x\t0x%08x" $x $y]
    close $f
    if {[catch {
        exec $py -B [file join $::zeta_sieve::here oracle triage.py] $base.tsv \
            --bits 512 {*}$exponents \
            --out $base.json 2>@1
    } review]} {error "Review failed or unresolved. Nothing excluded. $review"}
    puts $review
    if {![file isfile $base.json] || ![regexp -line {^1 unique points, 0 unresolved zero candidates$} $review]} {
        error "Review did not establish nonzero. Nothing excluded."
    }
    # The same expression as the native CEX loop, restricted to accepted inputs.
    zeta_cex_exclude arb_$tag $x $y 0
    puts "Saved $base.json. Excluded $tag for this session only. Rerunning $target."
    prove -property [list $target] -time_limit $::zeta_sieve::budget
}
puts "Ready. Use sieve_next with a witness-enabled symbolic run, or sieve_next 0x00008001 0x000e227d."
