# Monitor an existing JasperGold proof without launching or stopping any proof.
# From zeta/ in the Jasper GUI, when the Tcl prompt is available:
#   source watch_jasper.tcl
#   zeta_watch start 300       ;# now and every five minutes
#   zeta_watch now             ;# optional extra snapshot
#   zeta_watch stop            ;# cancel just this timer
# The timer needs the Jasper event loop. Foreground prove -all can block it.
# If busy, use Window > ProofGrid Manager > Enable > Proof Threads (RSS, host,
# PID), and the Properties table (Bound). No need to interrupt or re-source a run.
#
# From zeta/ in a second tcsh terminal, even during a blocking proof:
#   tclsh watch_jasper.tcl farm 60 | tee -a jasper-workers.log
#   tclsh watch_jasper.tcl farm 0              # one sample
#   tclsh watch_jasper.tcl farm 60 /path/to/active/jg.log
#   tclsh watch_jasper.tcl bounds report.txt   # read a saved text report
# Ctrl-C in that terminal stops only the sampler. LSF shows the current user's
# running reg jobs, including unrelated jobs. '-' means no observed engine ID.
# Job memory includes processes in that LSF job. Match host and PID to the GUI
# for a specific process. No job IDs are inferred from job order or engine type.
#
# Bound and ReportEngine are per-property report fields. The engine credited
# with the status may differ from the engine advancing a bound. Proof/trace
# attempts and min_length are never interpreted as bounds.

namespace eval ::zeta_watch {
    variable timer
    if {![info exists timer]} { set timer {} }
    variable directory
    if {![info exists directory]} { set directory {} }
}

proc ::zeta_watch::stamp {} {
    return [clock format [clock seconds] -format {%Y-%m-%dT%H:%M:%SZ} -gmt 1]
}

# Accept the detailed text report format and compact formal/run_theorem rows.
# Keep open ranges (e.g. "364 -") intact. Ignore synthetic precondition covers.
proc ::zeta_watch::bounds {path} {
    set fd [open $path r]
    set rows {}
    set name {}
    set count 0
    while {[gets $fd line] >= 0} {
        if {[regexp {^\s*Name\s*:\s*(\S+)} $line -> prop]} {
            set name $prop
            set status ?
            set bound ?
            set engine ?
        } elseif {[regexp {^\s*\[([0-9]+)\]\s+(\S+)\s+(\S+)\s+(\S+)\s+(Infinite|[0-9]+(?:\s*-\s*[0-9]*)?)\s+[0-9.]+\s*s\s*$} $line -> idx prop status engine bound]} {
            set name $prop
        } elseif {[regexp {^\s*(Result|Bound|Engine)\s*:\s*(.+?)\s*$} $line -> field value]} {
            switch -- $field {
                Result { set status $value }
                Bound  { set bound $value }
                Engine { set engine $value }
            }
        } else {
            continue
        }
        if {$name ne "" && $bound ne "?" && ![string match *:precondition* $name]} {
            dict set rows $name [list $status $bound $engine]
        }
    }
    close $fd
    if {[dict size $rows]} {
        puts [format "%-18s %-18s %-15s %s" Result Bound ReportEngine Property]
        dict for {name row} $rows {
            lassign $row status bound engine
            puts [format "%-18s %-18s %-15s %s" $status $bound $engine $name]
            incr count
        }
    }
    return $count
}

proc ::zeta_watch::snapshot {} {
    variable directory
    if {![llength [info commands ::report]]} {error "Run zeta_watch in JasperGold"}
    if {$directory eq ""} {
        set directory [file normalize [file join [pwd] sim_build jasper_watch [info hostname]-[pid]-[clock seconds]]]
    }
    file mkdir $directory
    set base [file join $directory [clock clicks -milliseconds]]
    puts "[stamp] Jasper property snapshot"
    # Jasper releases vary in their report options. Never overwrite a report.
    foreach {options suffix} {-detailed detailed.rpt {} rpt} {
        set path $base.$suffix
        if {[catch {::report {*}$options -file $path} msg]} {
            set why $msg
            continue
        }
        if {[file isfile $path] && [file size $path] > 0} {
            puts "Saved $path"
            if {[bounds $path]} {return}
        }
        set why "No known Bound rows in $path"
    }
    puts "Check the Properties table for live bounds ($why)."
    ::report
}

proc ::zeta_watch::tick {seconds} {
    variable timer
    set timer {}
    if {[catch {snapshot} message]} {puts "Jasper snapshot unavailable: $message"}
    set timer [after [expr {1000 * $seconds}] [list ::zeta_watch::tick $seconds]]
}

proc ::zeta_watch::interval {seconds} {
    if {![string is integer -strict $seconds] || $seconds < 30 || $seconds > 86400} {
        error "Choose a sampling interval of 30 to 86400 seconds"
    }
}

proc ::zeta_watch {action {seconds 300}} {
    variable ::zeta_watch::timer
    switch -- $action {
        now { ::zeta_watch::snapshot }
        start {
            ::zeta_watch::interval $seconds
            if {$timer ne ""} {after cancel $timer}
            if {[catch {::set_proofgrid_manager on} msg]} {
                puts "Enable ProofGrid Manager from the GUI ($msg)"
            }
            puts "Snapshots every $seconds s when Jasper services Tcl events. Stop with zeta_watch stop."
            ::zeta_watch::tick $seconds
        }
        stop {
            if {$timer ne ""} {after cancel $timer}
            set timer {}
            puts "Snapshot timer stopped. Jasper proof and ProofGrid collection unchanged."
        }
        default { error "Usage: zeta_watch start ?seconds? | now | stop" }
    }
}

# Read only new log lines. The job ID comes from the same line as the engine:
# 6.0.Ncustom3: LSF: Job name (LSB_JOBNAME): '...', id (LSB_JOBID): 1000
proc ::zeta_watch::read_ids {path} {
    variable offset
    variable identity
    variable ids
    file stat $path st
    set key [list $path $st(dev) $st(ino)]
    if {![info exists identity] || $identity ne $key || $offset > $st(size)} {
        set identity $key
        set offset 0
        set ids {}
    }
    set fd [open $path r]
    fconfigure $fd -translation binary
    seek $fd $offset
    while {[gets $fd line] >= 0} {
        if {[eof $fd]} {break}
        set offset [tell $fd]
        if {[regexp {(\S+):\s+LSF:.*\(LSB_JOBID\):\s*([0-9]+)\s*$} $line -> engine id]} {
            dict set ids $id $engine
        }
    }
    close $fd
    return $ids
}

proc ::zeta_watch::farm {{seconds 0} {log {}}} {
    if {$seconds ne "0"} {interval $seconds}
    if {$log eq ""} {
        set files [glob -nocomplain -types f -- rh_path_gui_*/sessionLogs/session_*/jg.log]
        if {[llength $files] == 1} {set log [lindex $files 0]}
    }
    if {$log ne ""} {
        if {![file isfile $log] || ![file readable $log]} {error "Cannot read $log"}
        puts "Engine IDs from $log. Verify this is the current session."
    } else {
        puts "No unique jg.log. Match host and PIDs in ProofGrid Manager, or pass the active log as the third argument."
    }
    set user $::tcl_platform(user)
    if {[auto_execok bjobs] eq ""} {error "Load your LSF environment first (bjobs missing)"}
    set fields {jobid:12 stat:5 exec_host:26 mem:14:M max_mem:14:M cpu_used:16 pids}
    while {1} {
        set ids {}
        if {$log ne "" && [catch {read_ids $log} ids]} {
            puts "Engine ID lookup unavailable: $ids"
            set ids {}
        }
        puts "[stamp] $user / reg / running jobs. MEM and MAX_MEM in MB."
        if {[catch {exec bjobs -r -u $user -q reg -o $fields 2>@1} data]} {
            puts "bjobs: $data"
        } else {
            foreach row [split $data \n] {
                set label -
                if {[regexp {^\s*JOBID\M} $row]} {set label EngineJob}
                if {[regexp {^\s*([0-9]+)\s} $row -> id] && [dict exists $ids $id]} {
                    set label [dict get $ids $id]
                }
                puts [format "%-20s %s" $label $row]
            }
        }
        flush stdout
        if {$seconds eq "0"} {break}
        after [expr {1000 * $seconds}]
    }
}

# No proof commands, timers, file writes or exit when sourced in Jasper.
if {[info exists ::argv0] && [info script] ne "" &&
    [file normalize [info script]] eq [file normalize $::argv0]} {
    switch -- [lindex $::argv 0] {
        farm { ::zeta_watch::farm {*}[lrange $::argv 1 end] }
        bounds {
            if {![::zeta_watch::bounds [lindex $::argv 1]]} {
                error "No recognized property bounds. Check the original report."
            }
        }
        default { puts "Usage: tclsh watch_jasper.tcl farm ?seconds? ?logfile? | bounds report_file" }
    }
}
