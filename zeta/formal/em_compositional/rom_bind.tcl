# Shared by run.tcl, run_assume_theorem.tcl and run_theorem_vcd.tcl; source it
# from zeta/. It checks sim_build/zeta_formal/rom_bind.sv, the bound table
# constants written by formal/em_compositional/rom_bind.py, and returns the
# analyze arguments that use it (see "Tables in JasperGold" in
# formal/em_compositional/README.md).

# The md5 of a file in lower-case hex, or "" when no md5 tool answers.
proc zeta_md5 {path} {
    if {![catch {package require md5}] && ![catch {md5::md5 -hex -file $path} answer]} {
        return [string tolower $answer]
    }
    if {![catch {exec md5sum $path} answer]} {
        return [lindex $answer 0]
    }
    if {![catch {exec md5 -q $path} answer]} {
        return [string trim $answer]
    }
    return ""
}

# ZETA_ROM_BIND (default 1) selects the bound tables. Returns
# {+define+ZETA_ROM_BIND=1 sim_build/zeta_formal/rom_bind.sv}, or {} for 0.
# Stops when the file is missing or a .mem file it lists has changed since it
# was written. ZETA_ROM_BIND_NO_MD5=1 skips the md5 comparison when no md5 tool
# is available (tcllib md5, md5sum or md5).
proc zeta_rom_bind_args {} {
    set rom_bind 1
    if {[info exists ::env(ZETA_ROM_BIND)] && $::env(ZETA_ROM_BIND) ne ""} {
        set rom_bind $::env(ZETA_ROM_BIND)
    }
    if {$rom_bind ni {0 1}} {
        error "ZETA_ROM_BIND must be 0 or 1, got '$rom_bind'"
    }
    if {!$rom_bind} {
        return {}
    }
    set no_md5 [expr {[info exists ::env(ZETA_ROM_BIND_NO_MD5)] && $::env(ZETA_ROM_BIND_NO_MD5) eq "1"}]
    set file sim_build/zeta_formal/rom_bind.sv
    if {![file isfile $file]} {
        error "Missing $file. Run python3 formal/em_compositional/rom_bind.py first (after gen_tables.py)."
    }
    set fh [open $file r]
    set head [read $fh 4096]
    close $fh
    # Older versions (1: a package and a bind into zeta_em_e2e; 2: one module
    # for all three harness tables; 3: one module per table, with localparam
    # arrays and genvar loops; 4: an entries module sized by ENTRY_ROWS, one
    # generate block per row) have the same table lines but do not match this
    # harness or did not load in JasperGold.
    if {![regexp -line {^// rom_bind format 5: } $head]} {
        error "$file was written by an older rom_bind.py. Rerun python3 formal/em_compositional/rom_bind.py."
    }
    set tables [regexp -all -inline -line {^// table (\S+) md5 ([0-9a-f]{32}) rows \d+$} $head]
    if {![llength $tables]} {
        error "$file lists no tables; regenerate it with python3 formal/em_compositional/rom_bind.py"
    }
    foreach {match table table_md5} $tables {
        if {![file isfile $table]} {
            error "Missing $table, listed in $file. Run python3 formal/euler_maclaurin/gen_tables.py first."
        }
        if {$no_md5} {
            continue
        }
        set now_md5 [zeta_md5 $table]
        if {$now_md5 eq ""} {
            error "No md5 tool answered for $table (tcllib md5, md5sum or md5). Set ZETA_ROM_BIND_NO_MD5=1 to use $file without the check."
        }
        if {$now_md5 ne $table_md5} {
            error "$table (md5 $now_md5) has changed since $file was written (md5 $table_md5). Rerun python3 formal/em_compositional/rom_bind.py."
        }
    }
    return [list +define+ZETA_ROM_BIND=1 $file]
}
