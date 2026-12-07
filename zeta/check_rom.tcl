# Open a trace of the e2e harness in JasperGold (for example the cex of
# ap_tables_loaded, ap_inv_np2_loaded, ap_bern_loaded or ap_entries_loaded),
# then source this file from zeta/. It reads the tables at cycle 1: the
# harness arrays, the outputs of the table modules u_zeta_rom_* that drive
# them under ZETA_ROM_BIND, and the tables inside exp_mpf and cexp_turns, each next
# to the row of its .mem file. It writes the same lines to check_rom.txt. A
# value JasperGold refuses shows as ?(<message>).
apply {{} {
    set rows {
        inv_np2_table[0]                   87'h0ffff6ac598a84f7145d95
        u_zeta_rom_inv_np2.inv_np2_table[0] 87'h0ffff6ac598a84f7145d95
        bern_table[0]                      87'h0ffffdaaaaaaaaaaaaaaab
        u_zeta_rom_bern.bern_table[0]        87'h0ffffdaaaaaaaaaaaaaaab
        entries[1]                         232'h00b17217f7d1cf79abc9e3b4001c3dc98f7e969bbb2d82160b957fbcf7
        u_zeta_rom_entries.entries[1]           232'h00b17217f7d1cf79abc9e3b4001c3dc98f7e969bbb2d82160b957fbcf7
        dut.u_npow.u_exp.consts[0]         96'h00b17217f7d1cf79abc9e3b4
        dut.u_npow.u_cexp.tbl[0]           96'h010000000000000000000000
        dut.u_npow.u_cexp.econsts[2]       96'h010000000000000000000000
    }
    set out [open check_rom.txt w]
    foreach {signal expected} $rows {
        if {[catch {visualize -get_value $signal 1 -radix hex} value]} {
            set value "?([string trim $value])"
        }
        set line [format "%-38s at 1 = %s   expected %s" $signal [string trim $value] $expected]
        puts $line
        puts $out $line
    }
    close $out
}}
