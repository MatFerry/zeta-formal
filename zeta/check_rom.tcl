# Open a trace of the e2e harness in JasperGold (for example the cex of
# ap_inv_np2_loaded, ap_bern_loaded or ap_entries_loaded), then source this
# file from zeta/. It reads the tables at cycle 1: a first, a middle and a
# last row of each harness array and of the outputs of the table modules
# u_zeta_rom_* that drive them under ZETA_ROM_BIND, and the first and last
# rows of the tables inside exp_mpf and cexp_turns, each next to the row of
# its .mem file. It writes the same lines to check_rom.txt. The harness is the
# top (run.tcl) or the instance e2e (snapshot wrappers, run_assume_theorem,
# run_theorem_vcd); the prefix is found by trying both. A value JasperGold
# refuses shows as ?(<message>).
apply {{} {
    set rows {
        inv_np2_table[0]                             87'h0ffff6ac598a84f7145d95
        u_zeta_rom_inv_np2.inv_np2_table[0]          87'h0ffff6ac598a84f7145d95
        inv_np2_table[4540]                          87'h0fffe8ccd77feb3c1d87db
        u_zeta_rom_inv_np2.inv_np2_table[4540]       87'h0fffe8ccd77feb3c1d87db
        inv_np2_table[9080]                          87'h0fffe6ce9900f5deaf185b
        u_zeta_rom_inv_np2.inv_np2_table[9080]       87'h0fffe6ce9900f5deaf185b
        bern_table[0]                                87'h0ffffdaaaaaaaaaaaaaaab
        u_zeta_rom_bern.bern_table[0]                87'h0ffffdaaaaaaaaaaaaaaab
        bern_table[25]                               87'h1fff788b5080e2fef4b9b4
        u_zeta_rom_bern.bern_table[25]               87'h1fff788b5080e2fef4b9b4
        bern_table[49]                               87'h1ffef8e6c832d09572a6e8
        u_zeta_rom_bern.bern_table[49]               87'h1ffef8e6c832d09572a6e8
        entries[1]                                   232'h00b17217f7d1cf79abc9e3b4001c3dc98f7e969bbb2d82160b957fbcf7
        u_zeta_rom_entries.entries[1]                232'h00b17217f7d1cf79abc9e3b4001c3dc98f7e969bbb2d82160b957fbcf7
        entries[4559]                                232'h086cd1e7c986a75515ba72e3015744c00a2e5b48f23a4a8ec0ad41fcae
        u_zeta_rom_entries.entries[4559]             232'h086cd1e7c986a75515ba72e3015744c00a2e5b48f23a4a8ec0ad41fcae
        entries[9118]                                232'h091e3cd00c20cdab441c99ca01738164cd3bb23e3c32e337e42fdfc1fa
        u_zeta_rom_entries.entries[9118]             232'h091e3cd00c20cdab441c99ca01738164cd3bb23e3c32e337e42fdfc1fa
        dut.u_npow.u_exp.consts[0]                   96'h00b17217f7d1cf79abc9e3b4
        dut.u_npow.u_exp.consts[23]                  96'h0000000000000000005c6e3c
        dut.u_npow.u_cexp.tbl[0]                     96'h010000000000000000000000
        dut.u_npow.u_cexp.tbl[2048]                  96'h00c90fdaa22168c234c4c663
        dut.u_npow.u_cexp.econsts[23]                96'h0000000000000000005c6e3c
    }
    set prefix ""
    foreach candidate {"" "e2e."} {
        set probe "${candidate}bern_table\[0\]"
        if {![catch {visualize -get_value $probe 1 -radix hex}]} {
            set prefix $candidate
            break
        }
    }
    set out [open check_rom.txt w]
    set lines [list "harness prefix: '$prefix'"]
    foreach {signal expected} $rows {
        if {[catch {visualize -get_value $prefix$signal 1 -radix hex} value]} {
            set value "?([string trim $value])"
        }
        set value [string trim $value]
        set mark [expr {[string equal -nocase [string map {_ {}} $value] $expected] ? "ok  " : "DIFF"}]
        lappend lines [format "%s %-46s at 1 = %s   expected %s" $mark $prefix$signal $value $expected]
    }
    foreach line $lines {
        puts $line
        puts $out $line
    }
    close $out
}}
