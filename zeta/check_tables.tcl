# Open the failing trace (for example ap_offline_rtl_enclosure of the M = 2
# first-zero neighbour run) in JasperGold, then source this file from zeta/.
# It prints the table values and the result in the trace next to what the
# bound tables and Verilator give, and writes the same lines to
# check_tables.txt. A value JasperGold refuses shows as ?(<message>).
apply {{} {
    proc check_value {signal cycle} {
        if {[catch {visualize -get_value $signal $cycle -radix hex} value]} {
            return "?($value)"
        }
        return [string trim $value]
    }
    set out [open check_tables.txt w]
    set lines {}
    lappend lines "dut.invnp2_q at 2  = [check_value dut.invnp2_q 2]   expected 87'h0ffff68dc6ae2c94f9c505"
    lappend lines "dut.lnn_q at 50    = [check_value dut.lnn_q 50]   expected 96'h00b17217f7d1cf79abc9e3b4"
    lappend lines "accepted at 1      = [check_value accepted 1]"
    # The first result: out_valid is 1 there.
    set first ""
    for {set cycle 1} {$cycle <= 12000} {incr cycle} {
        set value [check_value out_valid $cycle]
        if {[string match "?(*" $value]} {
            lappend lines "out_valid not readable at cycle $cycle: $value"
            break
        }
        if {[regexp {1$} $value]} {
            set first $cycle
            break
        }
    }
    lappend lines "first out_valid    = [expr {$first eq "" ? "none" : $first}]   expected 2669 (request at 1, 2668 cycles at M = 2)"
    if {$first ne ""} {
        foreach {signal expected} {
            z_re 87'h0ffff0d3ce9215cf34656c
            z_im 87'h1fffee9560c82c703b49cc
            offline_certificate.component_word "inside 87'h0ffff09eb27e78e4adf9d6 .. 87'h0ffff1843f6964be90fade"
            dut.bern_q 87'h1ffff7b60b60b60b60b60b
        } {
            lappend lines "$signal at $first = [check_value $signal $first]   expected $expected"
        }
    }
    foreach line $lines {
        puts $line
        puts $out $line
    }
    close $out
    rename check_value {}
}}
