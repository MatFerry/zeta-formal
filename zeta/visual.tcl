# Open a trace in JasperGold first (cp_result, or the cex of
# ap_offline_excludes_zero or ap_offline_rtl_enclosure), then source this file
# from zeta/. It prints the listed signals at the listed cycles and writes the
# same lines to visual.txt. A value JasperGold refuses to give, for example at
# a cycle past the end of the trace, shows as ?(<message>).
set visual_out [open visual.txt w]
foreach c {1 2 3 5 10 20 50 100 140 145 200 285 300 326 357} {
    set line "cycle $c:"
    foreach s {rst_n accepted pending dut.state entry_count bern_count dut.n_ctr dut.n_q dut.u_npow.state dut.u_mul.u_mul.vpipe out_valid} {
        if {[catch {visualize -get_value $s $c -radix hex} v]} { set v "?($v)" }
        append line " $s=$v"
    }
    puts $line
    puts $visual_out $line
}
close $visual_out
