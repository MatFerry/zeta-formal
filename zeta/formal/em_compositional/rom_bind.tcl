# Shared by run.tcl, run_assume_theorem.tcl and run_theorem_vcd.tcl; source it
# from zeta/. It checks sim_build/zeta_formal/rom_bind.sv, the bound table
# constants written by formal/em_compositional/rom_bind.py, and returns the
# analyze arguments that use it (see "Tables in JasperGold" in
# formal/em_compositional/README.md).

# Each source starts a new run: forget what the last one analyzed.
unset -nocomplain ::zeta_rom_bind_md5 ::zeta_rom_bind_mode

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
# Stops when the file is missing, when a .mem file it lists has changed since
# it was written, or when its text is not what rom_bind.py --check builds
# from the .mem files now (every row of every table, so an edit of the
# generated file is caught too). ZETA_ROM_BIND_NO_MD5=1 skips the md5
# comparison when no md5 tool is available (tcllib md5, md5sum or md5);
# ZETA_ROM_BIND_NO_VALUE_CHECK=1 skips the row check when no Python 3.9 or
# newer runs (ZETA_PYTHON, default python3). The md5 of the analyzed file is
# printed ("zeta: rom_bind.sv md5 ...") and kept in ::zeta_rom_bind_md5 (""
# when neither check could compute it), and how it was checked in
# ::zeta_rom_bind_mode; zeta_rom_bind_record writes both next to the results.
proc zeta_rom_bind_args {} {
    set ::zeta_rom_bind_md5 ""
    set ::zeta_rom_bind_mode "ZETA_ROM_BIND=0"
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
    set no_value_check [expr {[info exists ::env(ZETA_ROM_BIND_NO_VALUE_CHECK)] &&
                              $::env(ZETA_ROM_BIND_NO_VALUE_CHECK) eq "1"}]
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
    if {$no_value_check} {
        set ::zeta_rom_bind_md5 [zeta_md5 $file]
        set ::zeta_rom_bind_mode "rows not checked (ZETA_ROM_BIND_NO_VALUE_CHECK=1)"
        puts "zeta: $file md5 [expr {$::zeta_rom_bind_md5 eq "" ? "unknown" : $::zeta_rom_bind_md5}],\
              rows not checked against the .mem files (ZETA_ROM_BIND_NO_VALUE_CHECK=1)"
    } else {
        set python python3
        if {[info exists ::env(ZETA_PYTHON)] && $::env(ZETA_PYTHON) ne ""} {
            set python $::env(ZETA_PYTHON)
        }
        if {[auto_execok $python] eq ""} {
            error "No $python to run formal/em_compositional/rom_bind.py --check. Set ZETA_PYTHON to Python 3.9 or newer, or ZETA_ROM_BIND_NO_VALUE_CHECK=1 to use $file without checking its rows."
        }
        # Exit 1 with "differs ... at line" is a mismatch; anything else (a
        # missing source, an old Python, a traceback) means it could not check.
        if {[catch {exec $python formal/em_compositional/rom_bind.py --check --out $file 2>@1} answer]} {
            set status [expr {[lindex $::errorCode 0] eq "CHILDSTATUS" ? [lindex $::errorCode 2] : ""}]
            if {$status eq "1" && [string match "*differs from the .mem files at line*" $answer]} {
                error "$file does not match the .mem files: $answer"
            }
            error "rom_bind.py --check could not check $file with $python (it needs Python 3.9 or newer and the .mem files; set ZETA_PYTHON, or ZETA_ROM_BIND_NO_VALUE_CHECK=1 to skip the row check): $answer"
        }
        if {![regexp {md5 ([0-9a-f]{32}): every line matches} $answer -> ::zeta_rom_bind_md5]} {
            error "Unexpected answer from rom_bind.py --check: $answer"
        }
        set ::zeta_rom_bind_mode "every row checked against the .mem files"
        puts "zeta: $file md5 $::zeta_rom_bind_md5, $::zeta_rom_bind_mode"
    }
    return [list +define+ZETA_ROM_BIND=1 $file]
}

# Writes <results_dir>/<name>.rom_bind (rom_bind.sv, its md5 and how it was
# checked, tab separated) and prints the same line, so the record of which
# tables a run analyzed stays with its results (summarize.py prints it). Call
# it after the proof, with the name of the run's .tsv file. Without a
# zeta_rom_bind_args call since rom_bind.tcl was sourced, it removes a stale
# file of that name instead.
proc zeta_rom_bind_record {results_dir name} {
    set path [file join $results_dir $name.rom_bind]
    if {![info exists ::zeta_rom_bind_mode]} {
        catch {file delete $path}
        return
    }
    set md5 [expr {$::zeta_rom_bind_md5 eq "" ? "unknown" : $::zeta_rom_bind_md5}]
    set line [join [list sim_build/zeta_formal/rom_bind.sv "md5 $md5" $::zeta_rom_bind_mode] "\t"]
    puts "zeta: tables analyzed: [string map [list "\t" ", "] $line]"
    if {[catch {
        set out [open $path w]
        puts $out $line
        close $out
    } message]} {
        catch {close $out}
        puts "zeta: could not write $path: $message"
    }
}
