# Copy into zeta/ and source this file in the JasperGold Tcl console.
# Complete Euler-Maclaurin RTL and the three full ROMs must be present.
# Before the first run, also write the bound tables (ZETA_ROM_BIND):
#   python3 formal/em_compositional/rom_bind.py   (after gen_tables.py)
#
# The RH path environment (ZETA_RH_PATH, the "RH path" block at the end of
# formal/em_compositional/e2e/zeta_em_e2e.sv). The start point is free in a
# box around one candidate zero. From it the harness walks a Newton path: it
# asks for zeta at the point and one sigma step to the right, and moves by
# the rounded quotient zeta / (difference). The properties:
#
#   ap_path_ends_on_line    a start that is a counterexample of the RH property
#                           (|zeta| < 2^eps_exp off the line) ends on the line
#   ap_path_one_candidate   and on the one height t_cand
#   ap_path_not_lost        the heuristic does not give up on such a start
#   ap_path_descends        a path that moved ends on a smaller |zeta|
#   cp_path_start_cex, cp_path_cex_on_line, cp_path_done, cp_path_moved,
#   cp_path_converged, cp_path_lost
#
# The run has content only when cp_path_start_cex is covered: the three
# assertions about a counterexample start hold trivially when the box holds
# none (a zero with a large slope). Raise radius_exp by one then. With
# stage full at the first zero every cover is expected except cp_path_lost:
# every start in the box is within about 12 raw steps of a simple zero.
# cp_path_converged is reached from the candidate itself, whose move is zero.
# The walk job of stage plan starts only from listed counterexamples, which all
# move, so there cp_path_converged and cp_path_lost both stay uncovered.
#
# Settings below. t_cand is the candidate height in raw Q16.16 (the grid point
# next to the zero; 0xe227d is the first zero, t = 14.134720). radius_exp sets
# the size of the start set: counterexamples up to about 2^radius_exp raw
# steps from the zero at a typical slope. path_steps is the number of moves:
# 1 gives three requests (point, probe, candidate), and each further move two
# more. One move is a first-order step: its error grows with the square of the
# distance and with zeta''/zeta', so it is enough at the first zero (all 156
# off-line starts within 6 raw steps end on the candidate in Verilator), but at
# a close pair of zeros or with a wider box it can stop one step off the
# candidate. Use 2 or more there; the later moves correct the first and the
# last probe confirms the stop (cp_path_converged).
#
# The heuristics change with the height:
#   - eps_exp grows with t, because |zeta'| at the zeros does (medians in a
#     240-zero sample: about 1.6 below t = 70, 4 to 9 from t = 3,000 up), so a
#     fixed epsilon would shrink the set of counterexamples around each zero;
#   - the harness limits a move to a quarter of the mean zero spacing at the
#     height it is on, and gives the path up (path_lost) beyond that.
# Both are rules of thumb. A failure of ap_path_not_lost,
# ap_path_one_candidate or ap_path_ends_on_line first means the rule, or one
# move, was not enough at that height (close pairs of zeros are the known
# case), not that a zero is off the line.
#
# The box is 2^(radius_exp + slope_bits + 1) raw steps each way. It holds the
# whole set of counterexamples only when |zeta'| at the zero is about 0.5 or
# more; at a zero with a smaller slope the set is wider than the box and a
# passing run says nothing about the part outside.
#
# em_m is ZETA_EM_M. The archived M=2 sweep misses a small value at
# 0x8005 / 0xe227e. M=3 and 50 agree with Arb on this box. Use 50 elsewhere. A request takes 98 + 55*N + 130*M cycles (2,668 here), so a path
# with path_steps = 1 is about 8,000 cycles deep from reset.
#
# stage selects what runs:
#   full  the path above in one proof, start free in the box;
#   cex   stage 1 of the split proof: the same box as a window run (no path)
#         with the counterexample loop of run.tcl on ap_small_implies_near_half
#         (cex_max new ones per run; sourcing again continues the list). It
#         writes <results>/rh_path_<...>_cex.cex.tsv and, with the last status
#         of the assertion, .final.tsv. The planner requires a successful
#         final proof, request progress before exclusions and the list digest.
#   plan  stages 2 and 3: runs the manifest in
#         formal/em_compositional/rh_path/t<t_cand>_r<radius_exp>_s<path_steps>_m<em_m>/
#         with run_suite.tcl: one job per point the walks request (the RTL
#         gives the listed word) and one walk job on those words (the
#         datapath replaced by them, zeta_path_oracle). Write that directory
#         where Verilator runs, and commit it:
#           python3 formal/em_compositional/rh_path_plan.py plan --sweep
#         takes the starts from a Verilator sweep of the box, and makes each
#         point job start from a simulated state 200 cycles before its
#         result (snapshots/ in the directory); or, from a stage-1 list,
#           python3 formal/em_compositional/rh_path_plan.py plan \
#               --cex-list <results>/rh_path_..._cex.cex.tsv \
#               --final <results>/rh_path_..._cex.final.tsv
#         (with the same t_cand, radius_exp, path_steps and em_m; add
#         --word-proof reset for point jobs from reset). plan.tsv records
#         which. Then compare with
#           python3 formal/em_compositional/summarize.py <results>
#         plan_shard selects the jobs:
#           {}       all of them in this session, one results directory;
#           "<k>/<n>" only every n-th job from the k-th, so n sessions on n
#                    hosts share the manifest (each its own results directory).
#                    The walk job is the last line of the manifest: at the
#                    first zero 90/90 is the walk job alone;
#           each     every job in turn in this session, one shard of one job
#                    each (1/<jobs>, then 2/<jobs>, ...), each starting when
#                    the one before has ended, into
#                    sim_build/zeta_compositional/rh_path_<name>/shard<k>of<n>/.
#                    A finished shard gets a suite_done file. Resume reuses it
#                    only if its shard number and suite.sha256 match. Stale or
#                    partial directories are renamed *.aborted-<time>, so a
#                    lost session resumes where it stopped. plan_from starts
#                    at a later shard. progress.tsv in the same directory
#                    lists each shard's job, start, end and outcome. A
#                    finished shard may still have open properties. Delete
#                    suite_done to retry it with the same settings. While a session runs
#                    the plan, the file running there names its host and
#                    pid, and another session refuses to start until that
#                    process has ended (on another host: delete the file).
#         plan_time_limit (for example 4h; {} for none, whatever the session
#         has set) is the prove time limit of every job (ZETA_PROVE_TIME_LIMIT). Then compare all the
#         results directories in one call:
#           python3 formal/em_compositional/summarize.py <dir 1> ... <dir n>
#         (with each: .../rh_path_<name>/shard*of<n>).
#   certs the same, on formal/em_compositional/rh_certs/<the plan's name>/:
#         one job per start of the plan proving that the RTL component lies
#         in an Arb certificate window that excludes zero, so zeta is not
#         zero at that counterexample (rh_cert_plan.py; it reads the plan's
#         starts and words and needs python-flint where it generates them).
#         Before launch, the archived certificates and snapshots are checked
#         with ZETA_PYTHON (default python3), without recomputing Arb. plan_shard,
#         plan_from and plan_time_limit work as for plan; results go to
#         sim_build/zeta_compositional/rh_certs_<name>/ with each.
#         plan_reset_zero 1 starts the jobs of a --word-proof reset
#         directory with every register zero (ZETA_RESET_ZERO); snapshot
#         jobs set 0 themselves.
apply {{zeta_root} {
    # Default: the walk job of the first-zero plan (its path assertions on the
    # words listed in plan.tsv). The words themselves are the other 89 jobs:
    # plan_shard 1/90 to 89/90, or each. For another candidate zero, count
    # the lines of its jobs.tsv: <lines>/<lines> is its walk job.
    set stage plan
    set t_cand 0xe227d
    set radius_exp 1
    set path_steps 1
    set em_m 2
    set cex_max 1000
    set plan_shard 90/90
    set plan_from 1
    set plan_time_limit {}
    set plan_reset_zero 0
    # Keep a previous GUI experiment from weakening the proof or its ROM checks.
    set proof_settings [list ZETA_ASSUME_MUL 0 ZETA_ELABORATE_OPTIONS {} \
        ZETA_ROM_BIND 1 ZETA_ROM_BIND_NO_MD5 0 ZETA_ROM_BIND_NO_VALUE_CHECK 0]
    if {$stage ni {full cex plan certs}} {
        error "stage must be full, cex, plan or certs, got '$stage'"
    }

    set t_int [expr {$t_cand >> 16}]
    set slope_bits [expr {$t_int < 256 ? 1 : $t_int < 4096 ? 2 : 3}]
    set eps_exp [expr {-16 + $radius_exp + $slope_bits}]
    set half_box [expr {1 << ($radius_exp + $slope_bits + 1)}]
    if {$eps_exp > -10} {
        error "radius_exp $radius_exp gives eps_exp $eps_exp; the path needs -10 or less"
    }
    set t_lo [expr {max(0, $t_cand - $half_box)}]
    set t_hi [expr {min(0x7fffffff, $t_cand + $half_box)}]
    set name [format "t%08x_r%d_s%d_m%d" $t_cand $radius_exp $path_steps $em_m]
    if {$stage in {plan certs}} {
        # Stages 2 and 3 from the committed plan directory, or the
        # certificate jobs of its starts (rh_cert_plan.py).
        set plan_dir [file join $zeta_root formal em_compositional [expr {$stage eq "plan" ? "rh_path" : "rh_certs"}] $name]
        set plan_index [expr {$stage eq "plan" ? "plan.tsv" : "certificates.json"}]
        set plan_tool [expr {$stage eq "plan" ? "rh_path_plan.py plan" : "rh_cert_plan.py plan"}]
        foreach file [list $plan_index jobs.tsv expected.tsv] {
            if {![file isfile [file join $plan_dir $file]]} {
                error "Missing [file join $plan_dir $file]. Write it with $plan_tool (see the header) and update the tree."
            }
        }
        if {$plan_shard ni {"" each} && ![regexp {^[1-9][0-9]*/[1-9][0-9]*$} $plan_shard]} {
            error "plan_shard must be {}, <k>/<n> or each, got '$plan_shard'"
        }
        if {$plan_reset_zero ni {0 1}} {
            error "plan_reset_zero must be 0 or 1, got '$plan_reset_zero'"
        }
        if {$plan_time_limit ne "" && ![regexp {^[1-9][0-9]*[smh]?$} $plan_time_limit]} {
            error "plan_time_limit must be {} or a time such as 90m or 4h, got '$plan_time_limit'"
        }
        set python python3
        if {[info exists ::env(ZETA_PYTHON)] && $::env(ZETA_PYTHON) ne ""} {
            set python $::env(ZETA_PYTHON)
        }
        set comp [file join $zeta_root formal em_compositional]
        if {$stage eq "certs"} {
            puts [exec $python [file join $comp rh_cert_plan.py] check --dir $plan_dir 2>@1]
        }
        set plan_limit [expr {$plan_time_limit eq "" ? "none" : $plan_time_limit}]
        # Each run: shard, results directory ({} = run_suite.tcl's choice).
        set plan_runs [list $plan_shard {}]
        set plan_root {}
        if {$plan_shard eq "each"} {
            # Use exactly the settings given to run_suite.tcl below. The digest
            # covers the complete suite so jobs from two plans cannot be mixed.
            set identity_env {}
            foreach {key value} $proof_settings { lappend identity_env $key=$value }
            set plan_id [exec env {*}$identity_env ZETA_RESET_ZERO=$plan_reset_zero \
                ZETA_PROVE_TIME_LIMIT=$plan_limit $python [file join $comp suite_identity.py] $plan_dir 2>@1]
            set plan_jobs {}
            set in [open [file join $plan_dir jobs.tsv] r]
            while {[gets $in line] >= 0} {
                if {$line eq ""} continue
                set job ?
                regexp {(?:^|\t)ZETA_JOB=([^\t]+)} $line -> job
                lappend plan_jobs $job
            }
            close $in
            set n [llength $plan_jobs]
            if {![string is integer -strict $plan_from] || $plan_from < 1 || $plan_from > $n} {
                error "plan_from must be between 1 and $n (the jobs of the plan), got '$plan_from'"
            }
            set plan_root [file join $zeta_root sim_build zeta_compositional [expr {$stage eq "plan" ? "rh_path" : "rh_certs"}]_$name]
            file mkdir $plan_root
            set plan_runs {}
            for {set k $plan_from} {$k <= $n} {incr k} {
                lappend plan_runs $k/$n [file join $plan_root shard${k}of$n]
            }
            # One session at a time: a second one would rename the first
            # one's live directory and write into the same files.
            set owner_file [file join $plan_root running]
            if {[file exists $owner_file]} {
                set in [open $owner_file r]
                lassign [split [string trim [read $in]]] owner_host owner_pid
                close $in
                set owner_alive 1
                if {[string equal -nocase $owner_host [info hostname]] && [string is integer -strict $owner_pid]} {
                    set owner_alive [expr {$owner_pid == [pid] ? 0 :
                        [file isdirectory /proc/$owner_pid] || [catch {exec kill -0 $owner_pid}] == 0}]
                }
                if {$owner_alive} {
                    error "Another session (host $owner_host, pid $owner_pid) may still be running this plan. Source again once it has ended, or delete $owner_file if it has."
                }
                file delete $owner_file
            }
            set out [open $owner_file {WRONLY CREAT EXCL}]
            puts $out "[info hostname] [pid]"
            close $out
            puts "zeta rh_path: $n job(s), shards $plan_from to $n one after another, results in $plan_root"
        }
        set plan_failed {}
        set point_message {}
        foreach {shard results} $plan_runs {
            if {$results ne ""} {
                set k [lindex [split $shard /] 0]
                set job [lindex $plan_jobs [expr {$k - 1}]]
                set saved_id {}
                set saved_shard {}
                foreach {file key} {suite.sha256 saved_id shard.txt saved_shard} {
                    if {[file isfile [file join $results $file]]} {
                        set in [open [file join $results $file] r]
                        set $key [string trim [read $in]]
                        close $in
                    }
                }
                if {[file isfile [file join $results suite_done]] &&
                    $saved_id eq $plan_id && $saved_shard eq "$k $n"} {
                    puts "zeta rh_path: shard $shard ($job) finished before, skipped"
                    continue
                }
                if {[file exists $results]} {
                    set aside $results.aborted-[clock clicks]
                    file rename $results $aside
                    puts "zeta rh_path: stale or unfinished shard $shard archived in $aside"
                }
                set started [clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}]
                puts "zeta rh_path: shard $shard ($job) starts $started"
            }
            # The jobs pin the abstractions themselves; these keep a value left
            # in the session from reaching the suite, and run_suite.tcl's own
            # ZETA_RESULTS_DIR from outliving it.
            set plan_env [list {*}$proof_settings ZETA_MANIFEST_DIR $plan_dir ZETA_RESET_ZERO $plan_reset_zero \
                              ZETA_SNAPSHOT {} ZETA_SUITE_SHARD $shard]
            if {$results ne ""} {
                lappend plan_env ZETA_RESULTS_DIR $results ZETA_SUITE_EXPECTED_ID $plan_id
            }
            # {} is no limit: run.tcl's none, so a value left in the session does not apply.
            lappend plan_env ZETA_PROVE_TIME_LIMIT $plan_limit
            set plan_saved {}
            foreach key [lsort -unique [list {*}[dict keys $plan_env] ZETA_RESULTS_DIR]] {
                if {[info exists ::env($key)]} { dict set plan_saved $key $::env($key) }
            }
            dict for {key value} $plan_env { set ::env($key) $value }
            set point_dir [pwd]
            set code [catch {uplevel #0 [list source [file join $zeta_root formal em_compositional run_suite.tcl]]} \
                          point_message point_options]
            foreach key [lsort -unique [list {*}[dict keys $plan_env] ZETA_RESULTS_DIR]] { unset -nocomplain ::env($key) }
            dict for {key value} $plan_saved { set ::env($key) $value }
            cd $point_dir
            if {$results eq ""} {
                if {$code} {
                    return -options $point_options $point_message
                }
                continue
            }
            # One line per shard, whatever happened; suite_done only when the
            # suite ran to its end (its proofs may still be open or failing:
            # summarize.py says which).
            set ended [clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}]
            set outcome [expr {$code ? "error: [string map [list "\n" " " "\t" " "] $point_message]" : "ran"}]
            set out [open [file join $plan_root progress.tsv] a]
            puts $out [join [list $shard $job $started $ended $outcome] "\t"]
            close $out
            if {$code} {
                lappend plan_failed $shard
                puts "zeta rh_path: shard $shard ($job) stopped with an error: $point_message"
            } elseif {[file isdirectory $results]} {
                set out [open [file join $results suite_done] w]
                puts $out $ended
                close $out
            }
        }
        if {$plan_root ne ""} {
            file delete -force $owner_file
            set n [llength $plan_jobs]
            puts "zeta rh_path: compare with"
            puts "  python3 formal/em_compositional/summarize.py [file join $plan_root shard*of$n]"
            if {[llength $plan_failed]} {
                error "Shards that stopped with an error (rerun by sourcing again): $plan_failed"
            }
            return "zeta rh_path: shards $plan_from to $n done"
        }
        # Stop here: the full path below is another stage.
        return $point_message
    }
    if {$stage eq "cex"} {
        # Stage 1: the box as a window run with the counterexample loop. The
        # list's settings line must match what rh_path_plan.py computes.
        set point_config [list \
            ZETA_KIND e2e \
            ZETA_JOB [format "rh_path_t%08x_r%d_m%d_cex" $t_cand $radius_exp $em_m] \
            ZETA_RH_PATH 0 \
            ZETA_PATH_STEPS {} \
            ZETA_PATH_CANDIDATE_T {} \
            ZETA_PATH_PLAN {} \
            ZETA_CEX_LOOP $cex_max \
            ZETA_CEX_SKIP_RADIUS 0 \
            ZETA_ASSUME_SYMMETRY 0 \
            ZETA_ASSUME_XI_COLUMN 0 \
            ZETA_XI_CLAIM_EPS_EXP {} \
            ZETA_EM_M $em_m \
            ZETA_EPS_EXP $eps_exp \
            ZETA_EPS_FROM_RE_ONEHALF_EXP -16 \
            ZETA_SIGMA_LO [format "32'h%08x" [expr {0x8000 - $half_box}]] \
            ZETA_SIGMA_HI [format "32'h%08x" [expr {0x8000 + $half_box}]] \
            ZETA_T_LO [format "32'h%08x" $t_lo] \
            ZETA_T_HI [format "32'h%08x" $t_hi] \
            ZETA_CERTIFY_OFFLINE 0 \
            ZETA_CERT_ON_LINE {} \
            ZETA_SIGN_BOX 0 \
            ZETA_SYMBOLIC_BOX 0 \
            ZETA_SNAPSHOT {} \
            ZETA_ENTRY_ROWS {} \
            ZETA_EXPECT_RE {} \
            ZETA_EXPECT_IM {} \
            ZETA_EXPECT_EM_M {} \
            ZETA_BOX_EXPECT_RE {} \
            ZETA_BOX_EXPECT_IM {}]
    } else {
    set point_config [list \
        ZETA_KIND e2e \
        ZETA_JOB [format "rh_path_t%08x_r%d_s%d%s" $t_cand $radius_exp $path_steps \
                      [expr {$em_m == 50 ? "" : "_m$em_m"}]] \
        ZETA_RH_PATH 1 \
        ZETA_PATH_STEPS $path_steps \
        ZETA_PATH_CANDIDATE_T [format "32'h%08x" $t_cand] \
        ZETA_EM_M $em_m \
        ZETA_EPS_EXP $eps_exp \
        ZETA_EPS_FROM_RE_ONEHALF_EXP -16 \
        ZETA_SIGMA_LO [format "32'h%08x" [expr {0x8000 - $half_box}]] \
        ZETA_SIGMA_HI [format "32'h%08x" [expr {0x8000 + $half_box}]] \
        ZETA_T_LO [format "32'h%08x" $t_lo] \
        ZETA_T_HI [format "32'h%08x" $t_hi] \
        ZETA_CERTIFY_OFFLINE 0 \
        ZETA_CERT_ON_LINE {} \
        ZETA_SIGN_BOX 0 \
        ZETA_SYMBOLIC_BOX 0 \
        ZETA_SNAPSHOT {} \
        ZETA_ENTRY_ROWS {} \
        ZETA_EXPECT_RE {} \
        ZETA_EXPECT_IM {} \
        ZETA_PATH_PLAN {} \
        ZETA_CEX_LOOP {} \
        ZETA_CEX_SKIP_RADIUS {} \
        ZETA_CEX_FILE {} \
        ZETA_ASSUME_SYMMETRY 0 \
        ZETA_ASSUME_XI_COLUMN 0 \
        ZETA_XI_CLAIM_EPS_EXP {} \
        ZETA_EXPECT_EM_M {} \
        ZETA_BOX_EXPECT_RE {} \
        ZETA_BOX_EXPECT_IM {}]
    }
    lappend point_config {*}$proof_settings ZETA_RESET_ZERO 0 \
        ZETA_CERT_COMPONENT {} ZETA_CERT_NEGATIVE {} ZETA_CERT_RTL_LO {} \
        ZETA_CERT_RTL_HI {} ZETA_CERT_ERROR {}
    set point_saved {}
    foreach {key value} $point_config {
        if {[info exists ::env($key)]} {
            dict set point_saved $key $::env($key)
        }
        set ::env($key) $value
    }
    set point_dir [pwd]
    catch {source [file join $zeta_root formal em_compositional run.tcl]} point_message point_options
    foreach {key value} $point_config { unset -nocomplain ::env($key) }
    dict for {key value} $point_saved { set ::env($key) $value }
    cd $point_dir
    return -options $point_options $point_message
}} [file dirname [file normalize [info script]]]
