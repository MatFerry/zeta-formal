# From zeta/ in the JasperGold Tcl console: source run_theorem_vcd.tcl
#
# The off-line certificate point of run_first_zero_neighbor.tcl, started D
# cycles before the result of a simulation VCD instead of at reset (D = 200
# as generated). JasperGold's own reset simulation takes its model of the RTL
# there: it replays the reset timing and the one accepted request of the VCD,
# the request held on sigma_raw and t_raw throughout. (The testbench drives
# random values on the other edges. The point is fixed, which trace_replay.py
# requires, so the harness does not read the raw inputs and the state reached
# is the same; ap_vcd_state_<i> checks that.) The proof covers the last D
# cycles. run_theorem_vcd.sv, generated from the VCD by
# formal/em_compositional/sim/trace_replay.py, holds the point, the stimulus
# (its "replay:" line) and the checks:
#
#   ap_vcd_start_loaded    the proof starts at the replayed state
#   cp_vcd_state_checked   the comparison below was reached
#   ap_vcd_state_<i>       there, JasperGold's state equals the simulated one
#   ap_vcd_result_*        the result is the simulated one, at the simulated cycle
#   ap_offline_single_result, _completes, _rtl_enclosure, _excludes_zero
#                          the certificate properties of the harness on the result
#
# The request is accepted at cycle 0, inside the replay, so the proof never
# sees one: ap_offline_request_legal and ap_rom_covers_request come back
# proven with their antecedent never occurring, and their precondition covers
# unreachable. trace_replay.py checks the request instead (one accepted
# request, equal to the configured point).
#
# The reset command. Its spelling was not checked against a JasperGold
# release (the public pages found do not give it), so it is one setting:
#
#   ZETA_VCD_LOAD  vcd   reset -sequence <file>.vcd  (clk, rst_n, sigma_raw and
#                        t_raw of the top module, written by this script)
#                  rst   reset -sequence <file>.rst  (text: "signal value" lines
#                        and a cycle count on a line of its own)
#                  auto  vcd, and rst if JasperGold rejects it (default)
#                  cmd   the command in ZETA_VCD_RESET_CMD: this release's
#                        spelling for one of the two files, for example
#                        {reset -sequence {/results dir/run_theorem_vcd.vcd} ...}
#
# Both files are written under the results directory from the "replay:" line.
# The simulation dump itself is not a substitute: its scope is the testbench
# and it runs past the cycle the proof starts at. If JasperGold rejects both
# files, "help reset" gives this release's syntax.
#
# The gate. The three checks named first above tell whether whatever was
# loaded is right. The launcher goes on to the long proof only when
# ap_vcd_start_loaded is proven, cp_vcd_state_checked is covered and every
# ap_vcd_state_<i> is proven, and stops otherwise (ZETA_VCD_GATE=0 goes on
# regardless). The first two look at the wrapper's cycle counter only; the
# third is the one that looks at the design. A first run had the counter
# right and 243 of the 266 registers free, the state machine among them.
# ZETA_VCD_GATE_TIME_LIMIT bounds the proof of the comparisons (default
# none; a comparison left open stops the launcher like a failed one).
# theorem_vcd_state.tsv in the results directory lists every comparison with
# its register, the simulated value and the status.
#
# The registers left unknown. A register that JasperGold's reset simulation
# leaves unknown is free in the proof. Right after the reset command the
# launcher asks JasperGold for those registers and stores the answer in
# theorem_vcd_reset.txt. The spelling of that query was not checked against
# a release either: "get_reset_info -x_value -with_flops", then
# "get_reset_info -x_value", or the command in ZETA_VCD_RESET_INFO_CMD. A
# query that JasperGold rejects is reported and does not stop the run.
apply {{zeta_root} {
    set settings {
        ZETA_PROOFGRID_TCL ""
        ZETA_RESULTS_DIR ""
        ZETA_ELABORATE_OPTIONS ""
        ZETA_MAX_TRACE_LENGTH ""
        ZETA_ENGINE_MODE ""
        ZETA_PROVE_TIME_LIMIT ""
        ZETA_VCD_LOAD auto
        ZETA_VCD_RESET_CMD ""
        ZETA_VCD_GATE 1
        ZETA_VCD_GATE_TIME_LIMIT ""
        ZETA_VCD_RESET_INFO_CMD ""
    }
    foreach {key default} $settings {
        set config($key) $default
        if {[info exists ::env($key)] && $::env($key) ne ""} { set config($key) $::env($key) }
    }
    if {$config(ZETA_VCD_LOAD) ni {auto vcd rst cmd}} {
        error "ZETA_VCD_LOAD must be auto, vcd, rst or cmd, got '$config(ZETA_VCD_LOAD)'"
    }
    if {($config(ZETA_VCD_LOAD) eq "cmd") != ($config(ZETA_VCD_RESET_CMD) ne "")} {
        error "Set ZETA_VCD_RESET_CMD with ZETA_VCD_LOAD=cmd, and only then"
    }
    if {$config(ZETA_VCD_GATE) ni {0 1}} {
        error "ZETA_VCD_GATE must be 0 or 1, got '$config(ZETA_VCD_GATE)'"
    }
    set proofgrid $config(ZETA_PROOFGRID_TCL)
    if {$proofgrid ne ""} {
        set proofgrid [file normalize $proofgrid]
        if {![file isfile $proofgrid]} { error "Missing ProofGrid setup $proofgrid" }
    }
    set results_dir $config(ZETA_RESULTS_DIR)
    if {$results_dir eq ""} {
        set results_dir [file join $zeta_root sim_build zeta_compositional results]
    }
    set results_dir [file normalize $results_dir]

    # One property's field, whichever argument order this release takes.
    set field {{property name} {
        if {[catch {get_property_info -property $property -list $name} value] &&
            [catch {get_property_info $property -list $name} value]} {
            return "?"
        }
        if {![catch {llength $value} length] && $length == 2 && [lindex $value 0] eq $name} {
            set value [lindex $value 1]
        }
        return [string map [list "\t" " " "\n" " "] $value]
    }}

    set caller_dir [pwd]
    catch {
        cd $zeta_root
        foreach rom {entries_released inv_np2 bern} {
            if {![file isfile sim_build/zeta_formal/$rom.mem]} {
                error "Missing $rom.mem. Run python3 formal/euler_maclaurin/gen_tables.py from zeta/."
            }
        }
        foreach rom {expln_w64_exp cexp_w64} {
            if {![file isfile rtl/common/fn/tables/$rom.mem]} {
                error "Missing DUT ROM rtl/common/fn/tables/$rom.mem."
            }
        }

        # The stimulus, from the generated wrapper.
        set in [open run_theorem_vcd.sv r]
        set wrapper [read $in]
        close $in
        if {![regexp -line \
                {^// replay: reset_edges=([1-9][0-9]*) run_edges=([1-9][0-9]*) sigma_raw=(32'h[0-9a-f]{8}) t_raw=(32'h[0-9a-f]{8})$} \
                $wrapper -> reset_edges run_edges sigma t]} {
            error "run_theorem_vcd.sv has no 'replay:' line. Regenerate it with trace_replay.py."
        }
        file mkdir $results_dir
        # Fail before the proof, not after it, if the results cannot be stored.
        set probe [file join $results_dir theorem_vcd.tsv.[pid].tmp]
        close [open $probe w]
        file delete $probe
        # A run that stops early must not leave an older run's tables next
        # to this run's stimulus.
        file delete [file join $results_dir theorem_vcd.tsv] [file join $results_dir theorem_vcd.csv] \
            [file join $results_dir theorem_vcd_state.tsv] [file join $results_dir theorem_vcd_reset.txt]
        # The register and the simulated value behind each state comparison.
        foreach {- index register value} [regexp -all -inline \
                {ap_vcd_state_([0-9]+): assert property \(@\(posedge clk\)\s+cycle != START \|\| (\S+) == ([^;\s]+)\);} \
                $wrapper] {
            set compared($index) [list $register $value]
        }
        if {[array size compared] == 0} {
            error "run_theorem_vcd.sv has no ap_vcd_state_<i> comparison. Regenerate it with trace_replay.py."
        }

        # Text reset sequence: assignments, then the number of clock cycles
        # they are held for.
        set rst_file [file join $results_dir run_theorem_vcd.rst]
        set out [open $rst_file w]
        puts $out "rst_n 0\nsigma_raw $sigma\nt_raw $t\n$reset_edges\nrst_n 1\n$run_edges"
        close $out
        # The same as a VCD of the top-level inputs: a clock of period 10
        # rising at 5, 15, ...; reset released one unit after its last edge;
        # the file ends before the edge the proof starts at.
        set vcd_file [file join $results_dir run_theorem_vcd.vcd]
        set out [open $vcd_file w]
        puts $out "\$timescale 1ps \$end"
        puts $out "\$scope module run_theorem_vcd \$end"
        puts $out "\$var wire 1 A clk \$end"
        puts $out "\$var wire 1 B rst_n \$end"
        puts $out "\$var wire 32 C sigma_raw \[31:0\] \$end"
        puts $out "\$var wire 32 D t_raw \[31:0\] \$end"
        puts $out "\$upscope \$end"
        puts $out "\$enddefinitions \$end"
        binary scan [binary format H8 [string range $sigma 4 end]] B32 sigma_bits
        binary scan [binary format H8 [string range $t 4 end]] B32 t_bits
        puts $out "#0\n0A\n0B\nb$sigma_bits C\nb$t_bits D"
        set edges [expr {$reset_edges + $run_edges}]
        for {set edge 0} {$edge < $edges} {incr edge} {
            puts $out "#[expr {10 * $edge + 5}]\n1A"
            if {$edge == $reset_edges - 1} { puts $out "#[expr {10 * $edge + 6}]\n1B" }
            puts $out "#[expr {10 * $edge + 10}]\n0A"
        }
        close $out

        clear -all
        analyze -sv12 -f formal/em_compositional/jg.f \
            formal/em_compositional/e2e/zeta_em_e2e.sv run_theorem_vcd.sv
        elaborate -top run_theorem_vcd -disable_auto_bbox {*}$config(ZETA_ELABORATE_OPTIONS)
        clock clk

        switch $config(ZETA_VCD_LOAD) {
            vcd  { set attempts [list vcd [list reset -sequence $vcd_file]] }
            rst  { set attempts [list rst [list reset -sequence $rst_file]] }
            auto { set attempts [list vcd [list reset -sequence $vcd_file] \
                                      rst [list reset -sequence $rst_file]] }
            cmd  { set attempts [list cmd $config(ZETA_VCD_RESET_CMD)] }
        }
        set loaded ""
        foreach {label command} $attempts {
            puts "zeta: replay of $edges clock edges with: $command"
            if {[catch {uplevel #0 $command} message]} {
                puts "zeta: rejected ($message)"
                continue
            }
            set loaded $label
            break
        }
        if {$loaded eq ""} {
            error "JasperGold accepted no reset command. See 'help reset', then set\
                   ZETA_VCD_LOAD=cmd and ZETA_VCD_RESET_CMD to this release's command for\
                   [list $vcd_file] or [list $rst_file] (written as Tcl words)."
        }
        puts "zeta: reset loaded with '$loaded'"

        # Which registers did the reset simulation leave unknown? Those are
        # free in the proof.
        if {$config(ZETA_VCD_RESET_INFO_CMD) ne ""} {
            set queries [list $config(ZETA_VCD_RESET_INFO_CMD)]
        } else {
            set queries [list {get_reset_info -x_value -with_flops} {get_reset_info -x_value}]
        }
        set reset_file [file join $results_dir theorem_vcd_reset.txt]
        set answered 0
        foreach query $queries {
            if {[catch {uplevel #0 $query} answer]} {
                puts "zeta: '$query' rejected ($answer)"
                continue
            }
            set answered 1
            if {[catch {
                set out [open $reset_file w]
                puts $out "# reset loaded with '$loaded'"
                puts $out "# $query"
                puts $out $answer
                close $out
            } report_error]} {
                catch {close $out}
                puts "zeta: could not write $reset_file ($report_error)"
            } else {
                puts "zeta: answer of '$query' stored in $reset_file"
            }
            break
        }
        if {!$answered} {
            puts "zeta: no list of the registers left unknown by the reset. Set\
                  ZETA_VCD_RESET_INFO_CMD to this release's command for it."
        }

        if {$proofgrid ne ""} { uplevel #0 [list source $proofgrid] }
        if {$config(ZETA_MAX_TRACE_LENGTH) ne ""} {
            set_max_trace_length $config(ZETA_MAX_TRACE_LENGTH)
        }
        if {$config(ZETA_ENGINE_MODE) ne ""} { set_engine_mode $config(ZETA_ENGINE_MODE) }

        # Is the proof at the replayed state? Both answers are a few cycles
        # deep at most, so ask before the long proof.
        set properties [get_property_list]
        foreach name {ap_vcd_start_loaded cp_vcd_state_checked} {
            set gate($name) [lsearch -inline -glob $properties *$name]
            if {$gate($name) eq ""} { error "Property $name is not in the design" }
        }
        prove -property [list $gate(ap_vcd_start_loaded)]
        set start_status [string tolower [apply $field $gate(ap_vcd_start_loaded) status]]
        puts "zeta: ap_vcd_start_loaded is $start_status"
        if {$start_status eq "cex"} {
            if {$config(ZETA_VCD_GATE)} {
                error "The replay was not loaded ('$loaded'): the proof does not start at the\
                       replayed state. Try the other ZETA_VCD_LOAD, or ZETA_VCD_LOAD=cmd."
            }
        } else {
            if {$start_status ne "proven" && $config(ZETA_VCD_GATE)} {
                error "ap_vcd_start_loaded is '$start_status', not 'proven': cannot tell whether\
                       the replay was loaded ('$loaded'). Check it by hand; ZETA_VCD_GATE=0\
                       goes on regardless."
            }
            prove -property [list $gate(cp_vcd_state_checked)]
            set checked_status [string tolower [apply $field $gate(cp_vcd_state_checked) status]]
            puts "zeta: cp_vcd_state_checked is $checked_status"
            if {$checked_status eq "unreachable" && $config(ZETA_VCD_GATE)} {
                error "The replay went past cycle $run_edges ('$loaded'): the state comparison\
                       never runs."
            }
            if {$checked_status ne "covered" && $config(ZETA_VCD_GATE)} {
                error "cp_vcd_state_checked is '$checked_status', not 'covered': cannot tell\
                       whether the state comparison runs ('$loaded'). Check it by hand;\
                       ZETA_VCD_GATE=0 goes on regardless."
            }

            # The counter is right. Is the design? Each comparison is decided
            # in the first proof cycle.
            set state_properties {}
            foreach property $properties {
                if {[regexp {ap_vcd_state_([0-9]+)$} $property -> index]} {
                    if {![info exists compared($index)]} {
                        error "Property $property is not in run_theorem_vcd.sv as read"
                    }
                    lappend state_properties $index $property
                }
            }
            if {[llength $state_properties] != 2 * [array size compared]} {
                error "[expr {[llength $state_properties] / 2}] ap_vcd_state_<i> properties in\
                       the design, [array size compared] in run_theorem_vcd.sv"
            }
            set gate_options {}
            if {$config(ZETA_VCD_GATE_TIME_LIMIT) ni {"" none}} {
                set gate_options [list -time_limit $config(ZETA_VCD_GATE_TIME_LIMIT)]
            }
            set state_names {}
            foreach {index property} $state_properties { lappend state_names $property }
            prove -property $state_names {*}$gate_options
            set differ {}
            set open_ones {}
            set rows {}
            foreach {index property} $state_properties {
                set status [string tolower [apply $field $property status]]
                lassign $compared($index) register value
                lappend rows [join [list $property $register $value $status] "\t"]
                if {$status eq "cex"} {
                    lappend differ $register
                } elseif {$status ne "proven"} {
                    lappend open_ones $register
                }
            }
            set state_file [file join $results_dir theorem_vcd_state.tsv]
            if {[catch {
                set out [open $state_file w]
                puts $out [join $rows "\n"]
                close $out
            } report_error]} {
                catch {close $out}
                puts "zeta: could not write $state_file ($report_error)"
            }
            set total [array size compared]
            puts "zeta: state comparison: [expr {$total - [llength $differ] - [llength $open_ones]}]\
                  of $total registers equal the VCD, [llength $differ] differ,\
                  [llength $open_ones] not decided"
            if {[llength $differ] > 0} {
                puts "zeta: differ: [join [lrange $differ 0 19] { }][expr {[llength $differ] > 20 ? { ...} : {}}]"
                if {$config(ZETA_VCD_GATE)} {
                    error "[llength $differ] of $total registers do not have the VCD's value where\
                           the proof starts ('$loaded'), so the proof would not be about the\
                           simulated run. The list is in $state_file; the registers the reset\
                           left unknown, if JasperGold gave them, in $reset_file.\
                           ZETA_VCD_GATE=0 goes on regardless."
                }
            } elseif {[llength $open_ones] > 0 && $config(ZETA_VCD_GATE)} {
                error "[llength $open_ones] of $total state comparisons were not decided\
                       (list in $state_file): cannot tell whether the design is at the VCD's\
                       state. Raise ZETA_VCD_GATE_TIME_LIMIT; ZETA_VCD_GATE=0 goes on regardless."
            }
        }

        set prove_options {}
        if {$config(ZETA_PROVE_TIME_LIMIT) ni {"" none}} {
            set prove_options [list -time_limit $config(ZETA_PROVE_TIME_LIMIT)]
        }
        prove -all {*}$prove_options

        if {[catch {
            set tsv [file join $results_dir theorem_vcd.tsv]
            set temporary $tsv.[pid].tmp
            set out [open $temporary w]
            foreach property $properties {
                set row [list theorem_vcd $property]
                foreach name {type status min_length time} {
                    lappend row [apply $field $property $name]
                }
                puts $out [join $row "\t"]
            }
            close $out
            file rename -force $temporary $tsv
        } report_error]} {
            catch {close $out}
            catch {file delete $temporary}
            puts "Could not write the JasperGold TSV report ($report_error)."
        }
        if {[catch {report} report_error]} { puts "JasperGold report failed ($report_error)." }
        if {[catch {report -csv -include_type -file [file join $results_dir theorem_vcd.csv] \
                       -force} report_error]} {
            puts "Could not write the JasperGold CSV report ($report_error)."
        }
    } message options
    cd $caller_dir
    return -options $options $message
}} [file dirname [file normalize [info script]]]
