# JasperGold FPV entry point for the compositional Euler-Maclaurin demo.
#
#   env ZETA_KIND=<kind> [ZETA_JOB=<name>] ... jg -batch formal/em_compositional/run.tcl -proj <dir>
#
# One source of this script runs one case. ZETA_KIND selects it:
#   ctrl       controller of euler_maclaurin_top, datapath units black-boxed
#   unit_mul   handshake contract of mpf_mul
#   unit_add   handshake contract of mpf_add
#   unit_npow  handshake contract of npow_s_kernel
#   mpf_add    value contract of mpf_add (golden model and correct rounding)
#   mpf_mul    value contract of mpf_mul, the mantissa product cut
#   mag        magnitude checker against the exact reference
#   e2e        full RTL on an input domain, a sign box, or an offline tile
#              (ZETA_ASSUME_MUL=1: multipliers black-boxed, out = op1 * op2 assumed)
#   theorem    interval exclusion under explicit finite-grid contracts
#
# Not run by its author: JasperGold was not available where this was written.
# Commands that may differ between Jasper releases are wrapped so that a
# rejected reporting command cannot hide the proof results in the log.

proc zeta_env {name default} {
    if {[info exists ::env($name)] && $::env($name) ne ""} {
        return $::env($name)
    }
    return $default
}

proc zeta_int_env {name default} {
    set value [zeta_env $name $default]
    if {![regexp {^-?(0|[1-9][0-9]*)$} $value] ||
        $value < -2147483648 || $value > 2147483647} {
        error "$name must be a signed 32-bit decimal integer, got '$value'"
    }
    return $value
}

proc zeta_hex_value {name literal bits} {
    if {![regexp [format {^%d'h([0-9a-fA-F][0-9a-fA-F_]*)$} $bits] $literal -> digits]} {
        error "$name must be a $bits-bit hex literal, got '$literal'"
    }
    set hex [string map {_ ""} $digits]
    if {[expr 0x$hex] >= (1 << $bits)} {
        error "$name must fit in $bits bits, got '$literal'"
    }
    return [expr 0x$hex]
}

set proofgrid_tcl [zeta_env ZETA_PROOFGRID_TCL ""]
if {$proofgrid_tcl ne ""} {
    set proofgrid_tcl [file normalize $proofgrid_tcl]
    if {![file isfile $proofgrid_tcl]} {
        error "ProofGrid setup file does not exist: $proofgrid_tcl"
    }
}
set results_dir [file normalize [zeta_env ZETA_RESULTS_DIR \
    [file join [file dirname [info script]] ../../sim_build/zeta_compositional/results]]]
# A relative ZETA_CEX_FILE is relative to where the run was started, like
# ZETA_RESULTS_DIR.
set cex_file [zeta_env ZETA_CEX_FILE ""]
if {$cex_file ne ""} {
    set cex_file [file normalize $cex_file]
}
cd [file normalize [file join [file dirname [info script]] ../..]]
# zeta_md5, zeta_rom_bind_args and zeta_rom_bind_record (the bound tables,
# ZETA_ROM_BIND).
source formal/em_compositional/rom_bind.tcl
# A rom_bind.tcl older than this script (a tree updated file by file)
# would only fail after the proof, at the record; stop before it.
foreach zeta_proc {zeta_md5 zeta_rom_bind_args zeta_rom_bind_record} {
    if {[info commands $zeta_proc] eq ""} {
        error "formal/em_compositional/rom_bind.tcl is older than run.tcl (it has no $zeta_proc). Update it, with the rest of formal/em_compositional/, from the repository."
    }
}

set kind [zeta_env ZETA_KIND ""]
if {$kind ni {ctrl unit_mul unit_add unit_npow mag e2e gram limb_mul exp_mpf mpf_add mpf_mul dataflow theorem}} {
    error "Unknown ZETA_KIND '$kind'. Choose ctrl, unit_mul, unit_add, unit_npow, mag, e2e, gram, limb_mul, exp_mpf, mpf_add, mpf_mul, dataflow, or theorem."
}
set job [zeta_env ZETA_JOB $kind]
if {![regexp {^[A-Za-z0-9_.-]+$} $job]} {
    error "ZETA_JOB must be a plain file name, got '$job'"
}

set rtl {
    rtl/common/prim/lzc.sv
    rtl/common/prim/skid_buffer.sv
    rtl/arch/generic-sim/mul_tile.sv
    rtl/common/mp/limb_mul.sv
    rtl/common/mp/limb_shift.sv
    rtl/common/mp/limb_addsub.sv
    rtl/common/mp/mpf_mul.sv
    rtl/common/mp/mpf_add.sv
    rtl/common/fx/fx_mul_mod1.sv
    rtl/common/fn/exp_mpf.sv
    rtl/common/fn/cexp_turns.sv
    rtl/common/zeta/npow_s_kernel.sv
    rtl/common/zeta/euler_maclaurin_top.sv
}
set here formal/em_compositional
set defines {}
set extra_sources {}
set elaborate_options {}
set clock_command {clock clk}
# Signals cut after elaboration (free values), for the abstracted multipliers.
set stopat_signals {}
set reset_command {reset -expression {!rst_n}}
# Counterexample enumeration, kind e2e only (see ZETA_CEX_LOOP below).
set cex_loop 0

switch -- $kind {
    ctrl {
        set n_bound [zeta_int_env ZETA_CTRL_N_BOUND 0]
        set m_bound [zeta_int_env ZETA_CTRL_M_BOUND 0]
        if {$n_bound < 0 || $n_bound > 16777215 || $m_bound < 0 || $m_bound > 4095} {
            error "Controller bounds must fit the unsigned N and M input widths"
        }
        lappend defines +define+ZETA_CTRL_N_BOUND=$n_bound +define+ZETA_CTRL_M_BOUND=$m_bound
        lappend extra_sources $here/ctrl/em_ctrl_checker.sv $here/ctrl/em_ctrl_top.sv
        set top em_ctrl_top
        set elaborate_options {-bbox_m {npow_s_kernel mpf_mul mpf_add}}
    }
    unit_mul - unit_add - unit_npow {
        lappend extra_sources $here/units/em_unit_contract.sv
        set top em_${kind}_top
    }
    mag {
        lappend defines "+define+ZETA_EPS_EXP=[zeta_int_env ZETA_EPS_EXP -16]"
        set assume_normalized [zeta_int_env ZETA_MAG_ASSUME_NORMALIZED 1]
        if {$assume_normalized ni {0 1}} {
            error "ZETA_MAG_ASSUME_NORMALIZED must be 0 or 1, got '$assume_normalized'"
        }
        lappend defines +define+ZETA_MAG_ASSUME_NORMALIZED=$assume_normalized
        set rtl {}
        lappend extra_sources formal/euler_maclaurin/mpf_magnitude.sv $here/mag/mag_equiv.sv
        set top mag_equiv
        set reset_command {reset -none}
    }
    e2e {
        foreach rom {entries_released inv_np2 bern} {
            if {![file isfile sim_build/zeta_formal/$rom.mem]} {
                error "Missing $rom.mem. Run python3 formal/euler_maclaurin/gen_tables.py first."
            }
        }
        foreach rom {expln_w64_exp cexp_w64} {
            if {![file isfile rtl/common/fn/tables/$rom.mem]} {
                error "Missing DUT ROM rtl/common/fn/tables/$rom.mem."
            }
        }
        set sign_box [zeta_int_env ZETA_SIGN_BOX 0]
        set symbolic_box [zeta_int_env ZETA_SYMBOLIC_BOX 0]
        set certify_offline [zeta_int_env ZETA_CERTIFY_OFFLINE 0]
        set rh_path [zeta_int_env ZETA_RH_PATH 0]
        foreach {name value} [list ZETA_SIGN_BOX $sign_box ZETA_SYMBOLIC_BOX $symbolic_box \
                                   ZETA_CERTIFY_OFFLINE $certify_offline ZETA_RH_PATH $rh_path] {
            if {$value ni {0 1}} {
                error "$name must be 0 or 1, got '$value'"
            }
        }
        if {$sign_box + $symbolic_box + $certify_offline + $rh_path > 1} {
            error "Select only one of ZETA_SIGN_BOX, ZETA_SYMBOLIC_BOX, ZETA_CERTIFY_OFFLINE, and ZETA_RH_PATH"
        }
        # ZETA_RH_PATH=1: a Newton path from a start point in the input box to
        # a candidate grid point (the "RH path" block of e2e/zeta_em_e2e.sv).
        # ZETA_PATH_STEPS (1 to 16, default 4) bounds the moves, and
        # ZETA_PATH_CANDIDATE_T=32'h<t_raw> names the one height every
        # counterexample in the box must end on. ZETA_PATH_PLAN=<plan.tsv>
        # (stage 3 of the split path proof, rh_path_plan.py) replaces the
        # datapath by the plan's words: zeta_path_oracle, written below.
        set path_plan [zeta_env ZETA_PATH_PLAN ""]
        if {$rh_path} {
            foreach name {
                ZETA_ENTRY_ROWS ZETA_EXPECT_RE ZETA_EXPECT_IM ZETA_BOX_EXPECT_RE ZETA_BOX_EXPECT_IM
            } {
                if {[zeta_env $name ""] ne ""} {
                    error "$name cannot be set with ZETA_RH_PATH=1"
                }
            }
            set path_steps [zeta_int_env ZETA_PATH_STEPS 4]
            if {$path_steps < 1 || $path_steps > 16} {
                error "ZETA_PATH_STEPS must be between 1 and 16, got '$path_steps'"
            }
            lappend defines +define+ZETA_RH_PATH=1 +define+ZETA_PATH_STEPS=$path_steps
            set path_candidate [zeta_env ZETA_PATH_CANDIDATE_T ""]
            if {$path_candidate ne ""} {
                if {[zeta_hex_value ZETA_PATH_CANDIDATE_T $path_candidate 32] > 2147483647} {
                    error "ZETA_PATH_CANDIDATE_T must be a legal t_raw, below 2^31"
                }
                lappend defines "+define+ZETA_PATH_CANDIDATE_T=$path_candidate"
            }
            if {$path_plan ne "" && $path_candidate eq ""} {
                error "ZETA_PATH_PLAN needs ZETA_PATH_CANDIDATE_T, the height the plan was made for"
            }
        } else {
            foreach name {ZETA_PATH_STEPS ZETA_PATH_CANDIDATE_T ZETA_PATH_PLAN} {
                if {[zeta_env $name ""] ne ""} {
                    error "$name needs ZETA_RH_PATH=1"
                }
            }
        }
        if {$symbolic_box} {
            foreach name {
                ZETA_SIGMA_LO ZETA_SIGMA_HI ZETA_T_LO ZETA_T_HI ZETA_ENTRY_ROWS
                ZETA_EXPECT_RE ZETA_EXPECT_IM ZETA_BOX_EXPECT_RE ZETA_BOX_EXPECT_IM
            } {
                if {[zeta_env $name ""] ne ""} {
                    error "$name cannot be set with ZETA_SYMBOLIC_BOX=1"
                }
            }
            lappend defines +define+ZETA_SYMBOLIC_BOX=1
        }
        if {$certify_offline} {
            foreach name {ZETA_SIGMA_LO ZETA_SIGMA_HI ZETA_T_LO ZETA_T_HI} {
                if {[zeta_env $name ""] eq ""} {
                    error "$name is required with ZETA_CERTIFY_OFFLINE=1"
                }
            }
            foreach name {
                ZETA_ENTRY_ROWS ZETA_EXPECT_RE ZETA_EXPECT_IM ZETA_BOX_EXPECT_RE ZETA_BOX_EXPECT_IM
            } {
                if {[zeta_env $name ""] ne ""} {
                    error "$name cannot be set with ZETA_CERTIFY_OFFLINE=1"
                }
            }
            lappend defines +define+ZETA_CERTIFY_OFFLINE=1
        }
        # ZETA_CERT_ON_LINE=1: a certificate on the column sigma = 1/2 (the
        # sign of Hardy's Z; rh_cert_plan.py), with ZETA_CERTIFY_OFFLINE=1.
        set cert_on_line [zeta_int_env ZETA_CERT_ON_LINE 0]
        if {$cert_on_line ni {0 1}} {
            error "ZETA_CERT_ON_LINE must be 0 or 1, got '$cert_on_line'"
        }
        if {$cert_on_line} {
            if {!$certify_offline} {
                error "ZETA_CERT_ON_LINE needs ZETA_CERTIFY_OFFLINE=1"
            }
            lappend defines +define+ZETA_CERT_ON_LINE=1
        }
        foreach name {ZETA_CERT_COMPONENT ZETA_CERT_NEGATIVE ZETA_CERT_RTL_LO ZETA_CERT_RTL_HI ZETA_CERT_ERROR} {
            set literal [zeta_env $name ""]
            if {!$certify_offline} {
                if {$literal ne ""} {
                    error "$name needs ZETA_CERTIFY_OFFLINE=1"
                }
                continue
            }
            if {$name in {ZETA_CERT_COMPONENT ZETA_CERT_NEGATIVE}} {
                if {$literal ni {0 1}} {
                    error "$name must be 0 or 1 with ZETA_CERTIFY_OFFLINE=1"
                }
            } else {
                set word [zeta_hex_value $name $literal 87]
                if {$word >= (1 << 84) || ($word & (1 << 63)) == 0} {
                    error "$name must encode a positive finite normalized Z64 word"
                }
            }
            lappend defines "+define+$name=$literal"
        }
        # ZETA_ASSUME_SYMMETRY=1: the functional-equation assumption of the
        # harness, sigma >= 1/2 from t = 10 up. Point and window runs only.
        set assume_symmetry [zeta_int_env ZETA_ASSUME_SYMMETRY 0]
        if {$assume_symmetry ni {0 1}} {
            error "ZETA_ASSUME_SYMMETRY must be 0 or 1, got '$assume_symmetry'"
        }
        if {$assume_symmetry} {
            if {$sign_box + $symbolic_box + $certify_offline + $rh_path > 0} {
                error "ZETA_ASSUME_SYMMETRY applies to point and window runs only"
            }
            lappend defines +define+ZETA_ASSUME_SYMMETRY=1
            puts "zeta: ZETA_ASSUME_SYMMETRY restricts RTL requests to sigma >= 1/2 from t = 10 up. The omitted half remains unchecked."
        }
        # ZETA_ASSUME_XI_COLUMN=1: the monotonicity of |xi| right of the line
        # (Lean theorem BoundedH.boundedH for t < 32768, from the known zeros),
        # sigma <= 1/2 + tolerance from t = 10 up. The run checks the retained
        # columns at ZETA_EPS_EXP. The omitted RTL columns require a separate
        # uniform error bound to justify ZETA_XI_CLAIM_EPS_EXP. The sigma
        # tolerance must be given, or it follows the raised ZETA_EPS_EXP.
        set assume_xi [zeta_int_env ZETA_ASSUME_XI_COLUMN 0]
        if {$assume_xi ni {0 1}} {
            error "ZETA_ASSUME_XI_COLUMN must be 0 or 1, got '$assume_xi'"
        }
        set xi_claim_exp ""
        if {$assume_xi} {
            if {$sign_box + $symbolic_box + $certify_offline + $rh_path > 0} {
                error "ZETA_ASSUME_XI_COLUMN applies to point and window runs only"
            }
            if {[zeta_env ZETA_SNAPSHOT ""] ne ""} {
                error "ZETA_ASSUME_XI_COLUMN requires a run from reset to tag the accepted request"
            }
            if {[zeta_env ZETA_XI_CLAIM_EPS_EXP ""] eq "" || [zeta_env ZETA_EPS_FROM_RE_ONEHALF_EXP ""] eq ""} {
                error "ZETA_ASSUME_XI_COLUMN needs ZETA_XI_CLAIM_EPS_EXP (the conditional target) and ZETA_EPS_FROM_RE_ONEHALF_EXP (the sigma tolerance) set"
            }
            set xi_claim_exp [zeta_int_env ZETA_XI_CLAIM_EPS_EXP 0]
            lappend defines +define+ZETA_ASSUME_XI_COLUMN=1 "+define+ZETA_XI_CLAIM_EPS_EXP=$xi_claim_exp"
        } elseif {[zeta_env ZETA_XI_CLAIM_EPS_EXP ""] ne ""} {
            error "ZETA_XI_CLAIM_EPS_EXP needs ZETA_ASSUME_XI_COLUMN=1"
        }
        # ZETA_CEX_LOOP=<n>: collect up to n counterexamples of
        # ap_small_implies_near_half, excluding each one found and proving
        # again (the "counterexample enumeration" block further down).
        # ZETA_CEX_FILE is the list, read at the start and appended to, default
        # <results>/<job>.cex.tsv; it records the settings it was made with
        # and is refused under others. ZETA_CEX_SKIP_RADIUS=<r> excludes the
        # square of r raw steps around each one instead of the point alone.
        set cex_loop [zeta_int_env ZETA_CEX_LOOP 0]
        set cex_radius [zeta_int_env ZETA_CEX_SKIP_RADIUS 0]
        if {$cex_loop < 0 || $cex_radius < 0 || $cex_radius > 65535} {
            error "ZETA_CEX_LOOP must be 0 or more and ZETA_CEX_SKIP_RADIUS between 0 and 65535"
        }
        if {$cex_loop} {
            if {$sign_box + $symbolic_box + $certify_offline + $rh_path > 0} {
                error "ZETA_CEX_LOOP applies to point and window runs only"
            }
            lappend defines +define+ZETA_CEX_WITNESS=1
        } elseif {$cex_radius != 0 || $cex_file ne ""} {
            error "ZETA_CEX_SKIP_RADIUS and ZETA_CEX_FILE need ZETA_CEX_LOOP"
        }
        set eps_exp [zeta_int_env ZETA_EPS_EXP -16]
        lappend defines "+define+ZETA_EPS_EXP=$eps_exp"
        set eps1_exp [zeta_int_env ZETA_EPS_FROM_RE_ONEHALF_EXP $eps_exp]
        lappend defines "+define+ZETA_EPS_FROM_RE_ONEHALF_EXP=$eps1_exp"
        set entry_rows [zeta_env ZETA_ENTRY_ROWS ""]
        if {$entry_rows ne ""} {
            set entry_rows [zeta_int_env ZETA_ENTRY_ROWS 0]
            if {$entry_rows < 1 || $entry_rows > 9119} {
                error "ZETA_ENTRY_ROWS must be between 1 and 9119"
            }
            if {![file isfile sim_build/zeta_compositional/rom/entries_$entry_rows.mem]} {
                error "Missing ROM slice entries_$entry_rows.mem. Run gen_jobs.py first."
            }
            lappend defines +define+ZETA_ENTRY_ROWS=$entry_rows
        }
        if {!$symbolic_box} {
            set bounds {}
            foreach {name default} {
                ZETA_SIGMA_LO 32'h00000001 ZETA_SIGMA_HI 32'h0000ffff
                ZETA_T_LO 32'h00000000 ZETA_T_HI 32'h7fffffff
            } {
                set literal [zeta_env $name $default]
                lappend bounds [zeta_hex_value $name $literal 32]
                lappend defines "+define+$name=$literal"
            }
            lassign $bounds sigma_lo sigma_hi t_lo t_hi
            if {$sigma_lo < 1 || $sigma_lo > $sigma_hi || $sigma_hi > 65535 ||
                $t_lo > $t_hi || $t_hi > 2147483647} {
                error "The input box must lie in the legal Q16.16 domain with ordered bounds"
            }
            if {$assume_symmetry && $sigma_hi < 32768 && $t_lo >= 655360} {
                error "ZETA_ASSUME_SYMMETRY excludes the whole input box: it lies left of the line at t >= 10"
            }
            if {$assume_xi} {
                # The same checks as the harness, before elaboration, and the
                # claim printed once so that it can be read next to the result.
                set xi_tolerance [expr {$eps1_exp <= -16 ? 1 : $eps1_exp >= 16 ? (1 << 32) : (1 << ($eps1_exp + 16))}]
                set xi_column [expr {32768 + $xi_tolerance}]
                set xi_lift [expr {$t_hi <= 0x00600000 ? 1 : $t_hi <= 0x06000000 ? 2 : $t_hi <= 0x60000000 ? 3 : 4}]
                if {$xi_tolerance > 0x7fff} {
                    error "ZETA_ASSUME_XI_COLUMN needs a sigma tolerance below one half"
                }
                if {$eps_exp - $xi_claim_exp < $xi_lift} {
                    error "ZETA_ASSUME_XI_COLUMN needs ZETA_EPS_EXP >= ZETA_XI_CLAIM_EPS_EXP + $xi_lift for heights up to ZETA_T_HI"
                }
                set xi_prunes [expr {$sigma_hi > $xi_column ||
                                     ($assume_symmetry && $sigma_lo + $xi_tolerance <= 32768)}]
                if {$t_hi >= 655360 && $xi_prunes && !($sigma_lo <= $xi_column && $xi_column <= $sigma_hi)} {
                    error [format "ZETA_ASSUME_XI_COLUMN: the box does not hold the column 0x%08x that the removed requests are reduced to" $xi_column]
                }
                puts [format "zeta: ZETA_ASSUME_XI_COLUMN checks retained RTL points at 2^%d with sigma tolerance %d steps, limiting sigma_raw to 0x%08x from t = 10 up." \
                    $eps_exp $xi_tolerance $xi_column]
                puts [format "zeta: Omitted RTL columns remain unchecked. The conditional target 2^%d requires a uniform RTL error bound in addition to bounded H for exact xi." $xi_claim_exp]
            }
            if {$rh_path && ($sigma_hi > 65534 || $eps_exp > -10)} {
                error "ZETA_RH_PATH needs ZETA_SIGMA_HI <= 32'h0000fffe (the probe is one step right) and ZETA_EPS_EXP <= -10"
            }
        }
        if {$sign_box} {
            if {$sigma_lo >= $sigma_hi || $t_lo >= $t_hi || ($sigma_lo + $sigma_hi) % 2} {
                error "ZETA_SIGN_BOX needs ZETA_SIGMA_LO < ZETA_SIGMA_HI with an even sum and ZETA_T_LO < ZETA_T_HI"
            }
            if {[zeta_env ZETA_EXPECT_RE ""] ne "" || [zeta_env ZETA_EXPECT_IM ""] ne ""} {
                error "Use ZETA_BOX_EXPECT_RE/IM, not ZETA_EXPECT_RE/IM, with ZETA_SIGN_BOX"
            }
            lappend defines +define+ZETA_SIGN_BOX=1
            if {([zeta_env ZETA_BOX_EXPECT_RE ""] eq "") != ([zeta_env ZETA_BOX_EXPECT_IM ""] eq "")} {
                error "Set both ZETA_BOX_EXPECT_RE and ZETA_BOX_EXPECT_IM, or neither"
            }
            foreach name {ZETA_BOX_EXPECT_RE ZETA_BOX_EXPECT_IM} {
                set literal [zeta_env $name ""]
                if {$literal eq ""} continue
                zeta_hex_value $name $literal 522
                lappend defines "+define+$name=$literal"
            }
        } elseif {[zeta_env ZETA_BOX_EXPECT_RE ""] ne "" || [zeta_env ZETA_BOX_EXPECT_IM ""] ne ""} {
            error "ZETA_BOX_EXPECT_RE/IM need ZETA_SIGN_BOX=1"
        }
        if {([zeta_env ZETA_EXPECT_RE ""] eq "") != ([zeta_env ZETA_EXPECT_IM ""] eq "")} {
            error "Set both ZETA_EXPECT_RE and ZETA_EXPECT_IM, or neither"
        }
        foreach name {ZETA_EXPECT_RE ZETA_EXPECT_IM} {
            set literal [zeta_env $name ""]
            if {$literal eq ""} continue
            zeta_hex_value $name $literal 87
            lappend defines "+define+$name=$literal"
        }
        # ZETA_EM_M: Bernoulli correction terms, 1 to 50 (default 50). The
        # golden words were made with 50; a snapshot file records its own M.
        # ZETA_EXPECT_EM_M names the M that ZETA_EXPECT_RE/IM were made with
        # (default 50; the words of a path plan give theirs); it must be this
        # run's.
        set em_m [zeta_int_env ZETA_EM_M 50]
        if {$em_m < 1 || $em_m > 50} {
            error "ZETA_EM_M must be between 1 and 50, got '$em_m'"
        }
        set expect_em_m [zeta_int_env ZETA_EXPECT_EM_M 50]
        if {[zeta_env ZETA_EXPECT_EM_M ""] ne "" && [zeta_env ZETA_EXPECT_RE ""] eq ""} {
            error "ZETA_EXPECT_EM_M applies to ZETA_EXPECT_RE/IM"
        }
        if {[zeta_env ZETA_EXPECT_RE ""] ne ""} {
            if {$expect_em_m != $em_m} {
                error "ZETA_EXPECT_RE/IM were made with M = $expect_em_m (ZETA_EXPECT_EM_M); this run has ZETA_EM_M=$em_m"
            }
            lappend defines +define+ZETA_EXPECT_EM_M=$expect_em_m
        }
        if {$em_m != 50} {
            foreach name {ZETA_BOX_EXPECT_RE ZETA_BOX_EXPECT_IM} {
                if {[zeta_env $name ""] ne ""} {
                    error "$name was made with ZETA_EM_M=50; unset it or use ZETA_EM_M=50"
                }
            }
        }
        lappend defines +define+ZETA_EM_M=$em_m
        lappend extra_sources formal/euler_maclaurin/mpf_magnitude.sv $here/e2e/zeta_em_e2e.sv
        # ZETA_ROM_BIND (default 1): the tables of the harness and of the npow
        # unit come from the constants of sim_build/zeta_formal/rom_bind.sv
        # (three modules the harness instantiates, one per table, and modules
        # bound into exp_mpf and cexp_turns) instead of the initial $readmemh
        # loads (rom_bind.tcl
        # checks the file).
        foreach rom_bind_arg [zeta_rom_bind_args] {
            if {[string match +define+* $rom_bind_arg]} {
                lappend defines $rom_bind_arg
            } else {
                lappend extra_sources $rom_bind_arg
            }
        }
        if {$path_plan ne ""} {
            if {[zeta_int_env ZETA_ASSUME_MUL 0] || [zeta_int_env ZETA_RESET_ZERO 0]} {
                error "ZETA_PATH_PLAN needs ZETA_ASSUME_MUL=0 and ZETA_RESET_ZERO=0, as its point jobs"
            }
            # The plan must be the one made for this box, these thresholds and
            # these tables (rh_path_plan.py compares the two lines).
            if {$::zeta_rom_bind_md5 eq "" || $::zeta_rom_bind_mode ne "every row checked against the .mem files"} {
                error "ZETA_PATH_PLAN needs ZETA_ROM_BIND=1 with the row check: the plan names the tables its words were made with"
            }
            set path_settings [format \
                "eps_exp=%d eps1_exp=%d em_m=%d path_steps=%d t_cand=0x%08x sigma=0x%08x..0x%08x t=0x%08x..0x%08x rom=%s" \
                $eps_exp $eps1_exp $em_m $path_steps [zeta_hex_value ZETA_PATH_CANDIDATE_T $path_candidate 32] \
                $sigma_lo $sigma_hi $t_lo $t_hi $::zeta_rom_bind_md5]
            set oracle_file sim_build/zeta_compositional/path_oracle/$job.sv
            set python [zeta_env ZETA_PYTHON python3]
            if {[catch {exec $python $here/rh_path_plan.py oracle --plan $path_plan \
                            --out $oracle_file --settings $path_settings 2>@1} answer]} {
                error "No zeta_path_oracle for $path_plan: $answer"
            }
            puts "zeta: $answer"
            lappend defines +define+ZETA_PATH_ORACLE=1
            lappend extra_sources $oracle_file
        }
        set top zeta_em_e2e
        if {[zeta_int_env ZETA_RESET_ZERO 0]} {
            set reset_command {reset -expression {!rst_n} -non_resettable_regs 0}
        }
    }
    dataflow {
        # euler_maclaurin_top against zeta_em.py with the three units
        # black-boxed; see dataflow/em_dataflow.sv.
        set n_bound [zeta_int_env ZETA_DF_N_BOUND 0]
        set m_bound [zeta_int_env ZETA_DF_M_BOUND 0]
        if {$n_bound < 0 || $n_bound > 16777215 || $m_bound < 0 || $m_bound > 4095} {
            error "Dataflow bounds must fit the unsigned N and M input widths"
        }
        lappend defines +define+ZETA_DF_N_BOUND=$n_bound +define+ZETA_DF_M_BOUND=$m_bound
        lappend extra_sources $here/dataflow/em_dataflow.sv
        set top em_dataflow_top
        set elaborate_options {-bbox_m {npow_s_kernel mpf_mul mpf_add}}
    }
    limb_mul {
        # limb_mul with the multiplier tiles black-boxed; see arith/limb_mul_check.sv.
        set limbs [zeta_int_env ZETA_LIMBS 1]
        if {$limbs ni {1 2 3 4}} {
            error "ZETA_LIMBS must be 1, 2, 3 or 4, got '$limbs'"
        }
        set rtl {rtl/common/mp/limb_mul.sv rtl/arch/generic-sim/mul_tile.sv}
        lappend defines +define+ZETA_LIMBS=$limbs
        lappend extra_sources $here/arith/limb_mul_check.sv
        set top limb_mul_check_top
        set elaborate_options {-bbox_m mul_tile}
    }
    exp_mpf {
        # exp_mpf against the expln.py algorithm with its products cut; see
        # arith/exp_mpf_check.sv.
        set width [zeta_int_env ZETA_EXP_W 64]
        if {$width ni {64 128}} {
            error "ZETA_EXP_W must be 64 or 128, got '$width'"
        }
        if {![file isfile rtl/common/fn/tables/expln_w${width}_exp.mem]} {
            error "Missing DUT ROM rtl/common/fn/tables/expln_w${width}_exp.mem."
        }
        set rtl {rtl/common/fn/exp_mpf.sv}
        lappend defines +define+ZETA_EXP_W=$width
        lappend extra_sources $here/arith/exp_mpf_check.sv
        set top exp_mpf_check_top
        set stopat_signals {dut.p_mulk dut.p_kln2 dut.p_horner}
    }
    mpf_add {
        # mpf_add against mpfloat.py and round-to-nearest-even; see
        # arith/mpf_add_check.sv. The default format is Z64, the one the
        # dataflow and e2e jobs instantiate.
        set limbs [zeta_int_env ZETA_ADD_LIMBS 1]
        set limbw [zeta_int_env ZETA_ADD_LIMBW 64]
        set expw [zeta_int_env ZETA_ADD_EXPW 20]
        set split_sub [zeta_int_env ZETA_ADD_SUB -1]
        set d_lo [zeta_int_env ZETA_ADD_D_LO 0]
        set d_hi [zeta_int_env ZETA_ADD_D_HI -1]
        if {$limbs < 1 || $limbs > 4 || $limbw < 4 || $limbw > 64 || $expw < 5 || $expw > 24 ||
            $limbs * $limbw + 2 >= (1 << $expw)} {
            error "ZETA_ADD_LIMBS must be 1 to 4, ZETA_ADD_LIMBW 4 to 64, ZETA_ADD_EXPW 5 to 24 with 2^EXPW above the mantissa width + 2"
        }
        # An exponent difference is at most 2^EXPW - 1; a split above it would
        # hold no finite pair and pass for nothing.
        if {$split_sub ni {-1 0 1} || $d_lo < 0 || $d_lo >= (1 << $expw) ||
            ($d_hi >= 0 && $d_hi < $d_lo)} {
            error "ZETA_ADD_SUB must be -1, 0 or 1; ZETA_ADD_D_LO 0 to 2^EXPW - 1; ZETA_ADD_D_HI -1 or at least ZETA_ADD_D_LO"
        }
        set rtl {
            rtl/common/prim/lzc.sv
            rtl/common/mp/limb_shift.sv
            rtl/common/mp/limb_addsub.sv
            rtl/common/mp/mpf_add.sv
        }
        foreach {name value} [list ZETA_ADD_LIMBS $limbs ZETA_ADD_LIMBW $limbw ZETA_ADD_EXPW $expw \
                                   ZETA_ADD_SUB $split_sub ZETA_ADD_D_LO $d_lo ZETA_ADD_D_HI $d_hi] {
            lappend defines +define+$name=$value
        }
        lappend extra_sources $here/arith/mpf_add_check.sv
        set top mpf_add_check_top
    }
    mpf_mul {
        # mpf_mul against mpfloat.py and round-to-nearest-even, with the
        # mantissa product net cut; see arith/mpf_mul_check.sv. The default
        # format is Z64. ZETA_MUL_REAL=1 keeps the real multiplier.
        set limbs [zeta_int_env ZETA_MUL_LIMBS 1]
        set limbw [zeta_int_env ZETA_MUL_LIMBW 64]
        set expw [zeta_int_env ZETA_MUL_EXPW 20]
        set tw [zeta_int_env ZETA_MUL_TW 32]
        set real_product [zeta_int_env ZETA_MUL_REAL 0]
        if {$limbs < 1 || $limbs > 4 || $limbw < 4 || $limbw > 64 || $expw < 5 || $expw > 24} {
            error "ZETA_MUL_LIMBS must be 1 to 4, ZETA_MUL_LIMBW 4 to 64, ZETA_MUL_EXPW 5 to 24"
        }
        if {$tw < 2 || ($limbs * $limbw) % $tw != 0} {
            error "ZETA_MUL_TW must be at least 2 and divide the mantissa width"
        }
        if {$real_product ni {0 1}} {
            error "ZETA_MUL_REAL must be 0 or 1, got '$real_product'"
        }
        set rtl {
            rtl/arch/generic-sim/mul_tile.sv
            rtl/common/mp/limb_mul.sv
            rtl/common/mp/mpf_mul.sv
        }
        foreach {name value} [list ZETA_MUL_LIMBS $limbs ZETA_MUL_LIMBW $limbw ZETA_MUL_EXPW $expw \
                                   ZETA_MUL_TW $tw ZETA_MUL_REAL $real_product] {
            lappend defines +define+$name=$value
        }
        lappend extra_sources $here/arith/mpf_mul_check.sv
        set top mpf_mul_check_top
        if {!$real_product} {
            set stopat_signals {dut.p}
        }
    }
    gram {
        # Z(t) at two heights through rs_z_unit and rs_power_sum.
        set rtl {
            rtl/common/prim/lzc.sv
            rtl/arch/generic-sim/mul_tile.sv
            rtl/common/mp/limb_mul.sv
            rtl/common/mp/limb_shift.sv
            rtl/common/mp/limb_addsub.sv
            rtl/common/mp/mpf_mul.sv
            rtl/common/mp/mpf_add.sv
            rtl/common/mp/mpf_recip.sv
            rtl/common/fx/fx_mul_mod1.sv
            rtl/common/fn/log_mpf.sv
            rtl/common/fn/exp_mpf.sv
            rtl/common/fn/cexp_turns.sv
            rtl/common/fn/cexp_pipe.sv
            rtl/common/fn/theta_turns.sv
            rtl/common/zeta/rs_power_sum.sv
            rtl/common/zeta/rs_z_unit.sv
        }
        foreach rom {cexp_w64 expln_w64_exp expln_w128_exp expln_w128_ln theta_w64_fx theta_w64_mpf rsck_w64} {
            if {![file isfile rtl/common/fn/tables/$rom.mem]} {
                error "Missing DUT ROM rtl/common/fn/tables/$rom.mem."
            }
        }
        foreach name {ZETA_GRAM_T0 ZETA_GRAM_T1} {
            set literal [zeta_env $name ""]
            if {$literal eq ""} {
                error "$name must be set, as a 64'h<hex> Q32.32 height"
            }
            lappend bounds_$name [zeta_hex_value $name $literal 64]
            lappend defines "+define+$name=$literal"
        }
        if {[set bounds_ZETA_GRAM_T0] >= [set bounds_ZETA_GRAM_T1]} {
            error "ZETA_GRAM_T0 must be below ZETA_GRAM_T1"
        }
        set rows [zeta_int_env ZETA_GRAM_ROWS 0]
        if {$rows < 1 || $rows > 16777215} {
            error "ZETA_GRAM_ROWS must be a positive row count"
        }
        if {![file isfile sim_build/zeta_compositional/rom/rs_entries_$rows.mem]} {
            error "Missing RS table rs_entries_$rows.mem. Run gen_jobs.py first."
        }
        lappend defines +define+ZETA_GRAM_ROWS=$rows
        set literal [zeta_env ZETA_GRAM_EXPECT ""]
        if {$literal ne ""} {
            zeta_hex_value ZETA_GRAM_EXPECT $literal 174
            lappend defines "+define+ZETA_GRAM_EXPECT=$literal"
        }
        lappend extra_sources $here/gram/zeta_z_gram.sv
        set top zeta_z_gram
        # rs_z_unit and theta_turns now reset their launch strobes, so the
        # start state is free, as for the other cases.
        if {[zeta_int_env ZETA_RESET_ZERO 0]} {
            set reset_command {reset -expression {!rst_n} -non_resettable_regs 0}
        }
    }
    theorem {
        set rtl {}
        lappend extra_sources $here/theorem/zeta_grid_zero_theorem.sv
        set top zeta_grid_zero_theorem
        set reset_command {reset -none}
    }
}

# ZETA_SNAPSHOT=<file> (kind e2e): start from a simulated state instead of
# reset. The file is a zeta_em_e2e_snapshot wrapper written by
# sim/trace_snapshot.py; it ties off the design reset, and snap_rst_n only
# arms the one-cycle flag under which every register is pinned.
set snapshot [zeta_env ZETA_SNAPSHOT ""]
if {$snapshot ne ""} {
    if {$kind ne "e2e"} {
        error "ZETA_SNAPSHOT applies to ZETA_KIND=e2e only"
    }
    if {$rh_path} {
        error "ZETA_SNAPSHOT holds one request's state; it cannot start a ZETA_RH_PATH run"
    }
    if {$cex_loop} {
        error "ZETA_CEX_LOOP runs from reset on zeta_em_e2e; it cannot start from ZETA_SNAPSHOT"
    }
    set snapshot [file normalize $snapshot]
    if {![file isfile $snapshot]} {
        error "Snapshot file does not exist: $snapshot"
    }
    # The header line "// ZETA_EM_M=<m>" says which M the state was simulated
    # with; files from before that line was written were made with 50.
    set snap_fh [open $snapshot r]
    set snap_head [read $snap_fh 4096]
    close $snap_fh
    set snap_m 50
    regexp -line {^// ZETA_EM_M=(\d+)$} $snap_head -> snap_m
    if {$snap_m != $em_m} {
        error "The snapshot holds the state of an M = $snap_m run; ZETA_SNAPSHOT needs ZETA_EM_M=$snap_m, got $em_m"
    }
    if {$sign_box || $symbolic_box} {
        error "ZETA_SNAPSHOT holds the state of one request; it cannot start a ZETA_SIGN_BOX or ZETA_SYMBOLIC_BOX run (their registers are in no e2e/state_regs*.txt list)"
    }
    if {$sigma_lo != $sigma_hi || $t_lo != $t_hi} {
        error "ZETA_SNAPSHOT needs a single fixed point: set equal ZETA_SIGMA_LO/HI and equal ZETA_T_LO/HI"
    }
    # "// ZETA_SNAPSHOT_MODE=certificate|point": the register list the state
    # was pinned with (sim/state_regs.py). Files without the line were made
    # in the certificate mode. Each mode elaborates registers the other lacks.
    # A point-mode state was simulated with one request (ZETA_ONE_REQUEST=1,
    # whose register it pins), and the run must elaborate the same harness:
    # one request, so the proof ends with the first result.
    set snap_mode certificate
    regexp -line {^// ZETA_SNAPSHOT_MODE=(\w+)$} $snap_head -> snap_mode
    set run_mode [expr {$certify_offline ? "certificate" : "point"}]
    if {$snap_mode ne $run_mode} {
        error "The snapshot pins the registers of the $snap_mode mode; this run is in the $run_mode mode (ZETA_CERTIFY_OFFLINE=$certify_offline). Make the snapshot with the matching e2e/state_regs*.txt list."
    }
    # No accept occurs in a suffix. Check both captured coordinates against
    # this job before clear, including wrappers predating the mode header.
    set python [zeta_env ZETA_PYTHON python3]
    if {[catch {exec $python $here/check_snapshot.py $snapshot \
                    $sigma_lo $t_lo $em_m $run_mode 2>@1} answer]} {
        error "ZETA_SNAPSHOT request check failed: $answer"
    }
    if {$snap_mode eq "point"} {
        lappend defines +define+ZETA_ONE_REQUEST=1
    }
    # The snapshot pins bern_table to the bern.mem it was made from (header
    # "bern_table rows ... from bern.mem (md5 <hex>)"). If JasperGold loads a
    # different bern.mem here, the pins contradict the table in the first
    # cycle and every assertion is proven vacuously (cp_snapshot_result is
    # then unreachable), so refuse a known mismatch.
    if {[regexp -line {^// bern_table rows .* \(md5 ([0-9a-f]{32})\)} $snap_head -> snap_bern_md5]} {
        set bern_file sim_build/zeta_formal/bern.mem
        if {![file isfile $bern_file]} {
            puts "zeta: $bern_file is missing; the snapshot's bern_table pins supply the rows"
        } else {
            set bern_md5 [zeta_md5 $bern_file]
            if {$bern_md5 eq ""} {
                puts "zeta: could not compute the md5 of $bern_file; check by hand that it is $snap_bern_md5"
            } elseif {$bern_md5 ne $snap_bern_md5} {
                error "$bern_file (md5 $bern_md5) is not the bern.mem the snapshot was made from (md5 $snap_bern_md5): its pins would contradict the table and make every assertion vacuous. Regenerate the table with formal/euler_maclaurin/gen_tables.py, or the snapshot with sim/trace_snapshot.py."
            }
        }
    }
    lappend extra_sources $snapshot
    set top zeta_em_e2e_snapshot
    set reset_command {reset -expression {!snap_rst_n}}
}

# ZETA_ASSUME_MUL=1 (kind e2e): every multiplier becomes a black box with the
# assumption out = op1 * op2 (run_assume_theorem.sv at the project root).
# mul_tile is black-boxed, the combinational products are cut, and the bound
# assumptions give each of them its product back. The top stays zeta_em_e2e
# with this run's defines; the file's own top, run_assume_theorem, is the
# first-zero-neighbour point for a direct run.
set assume_mul [zeta_int_env ZETA_ASSUME_MUL 0]
if {$assume_mul ni {0 1}} {
    error "ZETA_ASSUME_MUL must be 0 or 1, got '$assume_mul'"
}
if {$assume_mul} {
    if {$kind ne "e2e"} {
        error "ZETA_ASSUME_MUL applies to ZETA_KIND=e2e only"
    }
    if {![file isfile run_assume_theorem.sv]} {
        error "ZETA_ASSUME_MUL needs run_assume_theorem.sv in zeta/. Update the checkout before sourcing."
    }
    lappend extra_sources run_assume_theorem.sv
    lappend elaborate_options -bbox_m mul_tile
    set dut_path [expr {$top eq "zeta_em_e2e_snapshot" ? "e2e.dut" : "dut"}]
    foreach product {
        u_npow.p_slnn u_npow.u_phase.product
        u_npow.u_exp.p_mulk u_npow.u_exp.p_kln2 u_npow.u_exp.p_horner
        u_npow.u_cexp.p_z u_npow.u_cexp.p_zre u_npow.u_cexp.p_zim
        u_npow.u_cexp.p_tc_re u_npow.u_cexp.p_ts_im u_npow.u_cexp.p_tc_im u_npow.u_cexp.p_ts_re
    } {
        lappend stopat_signals $dut_path.$product
    }
}

set max_trace_length [zeta_env ZETA_MAX_TRACE_LENGTH ""]
set engine_mode [zeta_env ZETA_ENGINE_MODE ""]
set prove_time_limit [zeta_env ZETA_PROVE_TIME_LIMIT ""]

# Fail before the proof, not after it, if the results cannot be stored.
file mkdir $results_dir
close [open [file join $results_dir $job.tsv.[pid].tmp] w]
file delete [file join $results_dir $job.tsv.[pid].tmp]
# The last status of an earlier counterexample loop does not describe this run.
file delete [file join $results_dir $job.final.tsv]

puts "zeta job $job (kind $kind): $defines"
unset -nocomplain ::zeta_cex_context
clear -all
analyze -sv12 {*}$defines {*}$rtl {*}$extra_sources
elaborate -top $top -disable_auto_bbox {*}$elaborate_options {*}[zeta_env ZETA_ELABORATE_OPTIONS ""]
{*}$clock_command
{*}$reset_command
foreach signal $stopat_signals {
    stopat $signal
}

if {$proofgrid_tcl ne ""} {
    puts "Loading ProofGrid setup [file tail $proofgrid_tcl]"
    uplevel #0 [list source $proofgrid_tcl]
}
# In simulation out_valid follows the accepted request after 98 + 55*N + 130*M
# cycles: at M = 50, 8,908 at N = 42 (zero 1) and 10,888 at N = 78 (zero 50);
# at ZETA_EM_M=2, 2,668 at N = 42.
# Formal trace length also depends on reset and sampling in Jasper.
if {$max_trace_length ne ""} {
    set_max_trace_length $max_trace_length
}
if {$engine_mode ne ""} {
    set_engine_mode $engine_mode
}
set prove_options {}
if {$prove_time_limit ni {"" none}} {
    set prove_options [list -time_limit $prove_time_limit]
}
proc zeta_property_field {property field} {
    if {[catch {get_property_info -property $property -list $field} value] &&
        [catch {get_property_info $property -list $field} value]} {
        return "?"
    }
    # The answer need not be a well-formed Tcl list.
    if {![catch {llength $value} length] && $length == 2 && [lindex $value 0] eq $field} {
        set value [lindex $value 1]
    }
    return [string map [list "\t" " " "\n" " "] $value]
}

# ---- counterexample enumeration (ZETA_CEX_LOOP) ------------------------------
# ap_small_implies_near_half fails at every off-line point with a small
# result. The loop proves it, reads the request of the failing transaction
# from the trace (the cex_witness registers of the harness), assumes that
# point is never requested, writes it to the list, and proves again, until
# the property no longer fails or the limit is reached. The list is read at
# the start, so a run continues where an earlier one stopped.
#
# Results. Before any exclusion exists the properties are proved once and
# <job>.tsv and <job>.csv are written. On a first run that is every property.
# On a continued run (a list with points) it is every property but the
# assertion itself, whose row there is then not processed: it is proved only
# after the exclusions. Its last status, with the exclusions in force, goes to
# <job>.final.tsv together with the reason the loop stopped.
#
# What that last status means. "proven": no trace that avoids the listed
# points (with a radius, their squares) fails the property, on the part of the
# box the assumptions allow (with ZETA_ASSUME_SYMMETRY the left half from
# t = 10 up is not checked; with ZETA_ASSUME_XI_COLUMN the columns right of
# 1/2 + tolerance from t = 10 up are not checked). Extending a result to
# omitted RTL columns requires a separate uniform error bound and a checked
# boundary point on each row. The last two fields of .final.tsv record the
# progress checks before exclusions and the md5 of the excluded list.
# "cex": the loop stopped early and counterexamples
# remain. "ar_cex": a trace on an abstraction was reported and not read.
# Unprocessed, processing, error or no answer: nothing is known. Anything else
# (undetermined): no further one was found within the bound or time reached.
#
# None of the JasperGold commands of this block has been run from here. What
# is assumed about the tool: the failing cycle is the property's max_length,
# else its min_length; "visualize -get_value <signal> <cycle> -radix hex"
# gives the value at that cycle; a new assumption resets earlier results. The
# forms tried, in order: -radix hex, -radix 16, no radix, and at last one bit
# at a time, all at the same explicit cycle (the tool's default frame only
# when no cycle length is known, and then for every field). A read is
# accepted only if out_valid and below_eps are 1 in it and sigma_latched
# agrees with the witness; otherwise the loop stops with a message.
proc zeta_cex_exclude {index sigma t radius} {
    if {$radius == 0} {
        set condition [format "sigma_input == 32'h%08x && t_input == 32'h%08x" $sigma $t]
    } else {
        set condition [format \
            "sigma_input >= 32'h%08x && sigma_input <= 32'h%08x && t_input >= 32'h%08x && t_input <= 32'h%08x" \
            [expr {max(0, $sigma - $radius)}] [expr {min(0xffffffff, $sigma + $radius)}] \
            [expr {max(0, $t - $radius)}] [expr {min(0xffffffff, $t + $radius)}]]
    }
    set expression "!(accepted && $condition)"
    if {[catch {assume -name zeta_cex_skip_$index $expression} first] &&
        [catch {assume $expression} second]} {
        error "could not add the exclusion assumption '$expression': $first / $second"
    }
}

# The value in a "visualize -get_value" reply: its last word (a reply over
# several cycles is taken to end with the last one). A word that names its own
# base as Verilog does (32'h..., 1'b1) is taken as it is; a bare word is read
# in the radix that was asked for; 0x... and 0b... are accepted next, and a
# bare 0 or 1 for one bit. Anything else, unknown bits (x, z) included, is an
# error.
proc zeta_cex_parse {reply width radix} {
    set words [regexp -all -inline {[^\s{}",;=]+} $reply]
    set word [string map {_ {}} [lindex $words end]]
    set base ""
    set digits ""
    if {[regexp {^(?:\d+)?'[sS]?([bBoOdDhH])([0-9a-fA-F]+)$} $word -> letter digits]} {
        set base [string tolower $letter]
    } elseif {$radix ne "" && [regexp {^[0-9a-fA-F]+$} $word]} {
        set base $radix
        set digits $word
    } elseif {[regexp {^0[xX]([0-9a-fA-F]+)$} $word -> digits]} {
        set base h
    } elseif {[regexp {^0[bB]([01]+)$} $word -> digits]} {
        set base b
    } elseif {$width == 1 && $word in {0 1}} {
        set base b
        set digits $word
    }
    set pattern [dict get {b {^[01]+$} o {^[0-7]+$} d {^[0-9]+$} h {^[0-9a-fA-F]+$} "" {^$}} $base]
    if {$base eq "" || ![regexp $pattern $digits]} {
        error "unexpected value '[string trim $reply]'"
    }
    switch -- $base {
        b { set value [expr 0b$digits] }
        o { set value [expr 0o$digits] }
        d { scan $digits %lld value }
        h { set value [expr 0x$digits] }
    }
    if {$value < 0 || $value >= (1 << $width)} {
        error "value '[string trim $reply]' does not fit $width bit(s)"
    }
    return $value
}

# One signal of the open trace at one cycle ("" for the cycle: not given).
# With a cycle, only forms that name it are tried: a fallback to the tool's
# default frame could pair a value of another cycle with the others read
# here. Without one, every read uses the default frame.
proc zeta_cex_value {signal width cycle} {
    set forms {}
    foreach where [list [expr {$cycle eq "" ? {} : [list $cycle]}]] {
        if {$width > 1} {
            lappend forms [list h [list visualize -get_value $signal {*}$where -radix hex]]
            lappend forms [list h [list visualize -get_value $signal {*}$where -radix 16]]
        }
        lappend forms [list "" [list visualize -get_value $signal {*}$where]]
    }
    set messages {}
    foreach form $forms {
        lassign $form radix command
        if {[catch {uplevel #0 $command} reply]} {
            lappend messages "'$command': $reply"
        } elseif {[catch {zeta_cex_parse $reply $width $radix} value]} {
            lappend messages "'$command': $value"
        } else {
            return $value
        }
    }
    if {$width > 1} {
        # Last resort: one bit at a time, which no radix can change.
        set value 0
        for {set bit [expr {$width - 1}]} {$bit >= 0} {incr bit -1} {
            if {[catch {zeta_cex_value [format {%s[%d]} $signal $bit] 1 $cycle} digit]} {
                lappend messages $digit
                error "could not read $signal from the trace: [join $messages { / }]"
            }
            set value [expr {($value << 1) | $digit}]
        }
        return $value
    }
    error "could not read $signal from the trace: [join $messages { / }]"
}

proc zeta_cex_read {target} {
    if {[catch {visualize -violation -property $target} first] &&
        [catch {visualize -violation -property $target -new_window} second]} {
        error "could not open the trace of $target: $first / $second"
    }
    # The failing cycle is taken to be the last one of the trace.
    set cycles {}
    foreach field {max_length min_length} {
        set length [zeta_property_field $target $field]
        if {[string is integer -strict $length] && $length >= 1 && $length ni $cycles} {
            lappend cycles $length
        }
    }
    if {![llength $cycles]} {
        set cycles [list ""]
    }
    set tried {}
    foreach cycle $cycles {
        set out_valid [zeta_cex_value out_valid 1 $cycle]
        set below_eps [zeta_cex_value below_eps 1 $cycle]
        if {$out_valid && $below_eps} {
            set sigma [zeta_cex_value cex_witness.sigma 32 $cycle]
            set t [zeta_cex_value cex_witness.t 32 $cycle]
            set latched [zeta_cex_value sigma_latched 32 $cycle]
            if {$latched != $sigma} {
                error [format "sigma_latched 0x%08x differs from cex_witness.sigma 0x%08x at cycle %s" \
                    $latched $sigma $cycle]
            }
            return [list $sigma $t]
        }
        lappend tried "cycle [expr {$cycle eq "" ? "not given" : $cycle}]: out_valid $out_valid, below_eps $below_eps"
    }
    error "the cycle read is not the failing cycle ([join $tried {; }])"
}

proc zeta_cex_target {} {
    set matches {}
    foreach property [get_property_list] {
        if {[lindex [split $property .] end] eq "ap_small_implies_near_half"} {
            lappend matches $property
        }
    }
    if {[llength $matches] != 1} {
        error "expected one ap_small_implies_near_half property, found [llength $matches]"
    }
    return [lindex $matches 0]
}

# A proven output implication alone says nothing about a stalled request.
# Record the four independent protocol results before adding exclusions.
proc zeta_cex_progress {} {
    set properties [get_property_list]
    set progress {}
    foreach name {ap_request_order ap_request_completes ap_request_ready ap_result_has_request} {
        set matches [lsearch -all -inline -regexp $properties [format {(^|\.)%s$} $name]]
        set status unknown
        if {[llength $matches] == 1} {
            set status [string tolower [string trim [zeta_property_field [lindex $matches 0] status]]]
            if {![regexp {^[a-z0-9_]+$} $status]} { set status unknown }
        }
        lappend progress $name=$status
    }
    return $progress
}

# Why a point cannot be a counterexample of this run; "" if it can. The
# limits are {sigma_lo sigma_hi t_lo t_hi eps1_exp assume_symmetry assume_xi},
# passed in because run.tcl may be sourced inside a procedure (run_rh.tcl does).
proc zeta_cex_reject {sigma t limits} {
    lassign $limits sigma_lo sigma_hi t_lo t_hi eps1_exp assume_symmetry assume_xi
    if {$sigma < $sigma_lo || $sigma > $sigma_hi || $t < $t_lo || $t > $t_hi} {
        return "outside the input box"
    }
    set tolerance [expr {$eps1_exp <= -16 ? 1 : $eps1_exp >= 16 ? (1 << 32) : (1 << ($eps1_exp + 16))}]
    if {abs($sigma - 32768) < $tolerance} {
        return "within the sigma tolerance of the line"
    }
    if {$assume_symmetry && $sigma < 32768 && $t >= 655360} {
        return "ruled out by the symmetry assumption"
    }
    if {$assume_xi && $sigma > 32768 + $tolerance && $t >= 655360} {
        return "ruled out by the xi column assumption"
    }
    return ""
}

# One line per property: job, property, type, status, trace length, time.
proc zeta_write_results {results_dir job} {
    if {[catch {
        set properties [get_property_list]
        set tsv [file join $results_dir $job.tsv]
        set temp_tsv $tsv.[pid].tmp
        set out [open $temp_tsv w]
        foreach property $properties {
            puts $out [join [list $job $property \
                [zeta_property_field $property type] \
                [zeta_property_field $property status] \
                [zeta_property_field $property min_length] \
                [zeta_property_field $property time]] "\t"]
        }
        close $out
        file rename -force $temp_tsv $tsv
    } message]} {
        puts "zeta: could not write [file join $results_dir $job.tsv]: $message"
    }
    # Which rom_bind.sv the run analyzed, and how it was checked: <job>.rom_bind
    # (removed for a kind without bound tables).
    if {[catch {zeta_rom_bind_record $results_dir $job} message]} {
        puts "zeta: could not record the tables: $message"
    }
    if {[catch {report} message]} {
        puts "zeta: report failed: $message"
    }
    if {[catch {report -csv -include_type -file [file join $results_dir $job.csv] -force} message]} {
        puts "zeta: report -csv failed: $message"
    }
}

# Retain the actual thresholds and domain for interactive review. The GUI
# launcher restores ::env when it returns, including any previous thresholds.
if {$kind eq "e2e" && !$sign_box && !$symbolic_box && !$certify_offline && !$rh_path} {
    # The list belongs to one configuration: its second line records it.
    # The tables and abstractions are part of it: a list found on other
    # tables, or with the multipliers cut, says nothing about this design.
    set cex_rom [expr {![info exists ::zeta_rom_bind_mode] ? "unknown" :
                       $::zeta_rom_bind_mode eq "ZETA_ROM_BIND=0" ? "readmemh" :
                       $::zeta_rom_bind_md5 eq "" ? "unknown" : $::zeta_rom_bind_md5}]
    set cex_settings [format \
        "# settings: eps_exp=%d eps1_exp=%d symmetry=%d em_m=%d radius=%d sigma=0x%08x..0x%08x t=0x%08x..0x%08x rom=%s assume_mul=%d reset_zero=%d" \
        $eps_exp $eps1_exp $assume_symmetry $em_m $cex_radius $sigma_lo $sigma_hi $t_lo $t_hi \
        $cex_rom $assume_mul [zeta_int_env ZETA_RESET_ZERO 0]]
    # Only under the xi column assumption, so that older lists stay valid.
    if {$assume_xi} {
        append cex_settings [format " xi_column=1 claim_eps_exp=%d" $xi_claim_exp]
    }
    set cex_limits [list $sigma_lo $sigma_hi $t_lo $t_hi $eps1_exp $assume_symmetry $assume_xi]
    set ::zeta_cex_context [dict create settings $cex_settings limits $cex_limits]
}

if {!$cex_loop} {
    prove -all {*}$prove_options
    zeta_write_results $results_dir $job
} else {
    if {$cex_file eq ""} {
        set cex_file [file join $results_dir $job.cex.tsv]
    }
    file mkdir [file dirname $cex_file]
    set cex_seen [dict create]
    set cex_loaded {}
    set cex_text ""
    if {[file isfile $cex_file]} {
        set cex_in [open $cex_file r]
        set cex_text [read $cex_in]
        close $cex_in
    }
    if {[string trim $cex_text] eq ""} {
        # No list yet (or an empty file): start one.
        set cex_text "# Counterexamples of ap_small_implies_near_half, job $job: sigma_raw, t_raw.\n$cex_settings\n"
        set cex_out [open $cex_file w]
        puts -nonewline $cex_out $cex_text
        close $cex_out
    } else {
        # Every settings line must be this run's, and there must be one.
        set cex_found ""
        foreach line [split $cex_text "\n"] {
            set line [string trim $line]
            if {[string match "# settings:*" $line] && ($cex_found eq "" || $line ne $cex_settings)} {
                set cex_found $line
            }
        }
        if {$cex_found ne $cex_settings} {
            error "The list $cex_file was made with other settings.\n  file: [expr {$cex_found eq "" ? "(no settings line)" : $cex_found}]\n  run:  $cex_settings\nMove it aside, or name another list with ZETA_CEX_FILE."
        }
        foreach line [split $cex_text "\n"] {
            set line [string trim $line]
            if {$line eq "" || [string index $line 0] eq "#"} continue
            if {![regexp {^0x([0-9a-fA-F]{1,8})\s+0x([0-9a-fA-F]{1,8})$} $line -> sigma_hex t_hex]} {
                error "Bad line in $cex_file: '$line' (expected 0x<sigma_raw> 0x<t_raw>)"
            }
            set cex_point [list [expr 0x$sigma_hex] [expr 0x$t_hex]]
            set cex_reason [zeta_cex_reject {*}$cex_point $cex_limits]
            if {$cex_reason ne ""} {
                error "Point '$line' of $cex_file is $cex_reason: the list is not of this run"
            }
            if {[dict exists $cex_seen $cex_point]} continue
            dict set cex_seen $cex_point 1
            lappend cex_loaded $cex_point
        }
        if {$cex_text ne "" && [string index $cex_text end] ne "\n"} {
            set cex_out [open $cex_file a]
            puts $cex_out ""
            close $cex_out
            append cex_text "\n"
        }
    }
    set cex_target [zeta_cex_target]

    # The properties once, before any exclusion (a new assumption is taken
    # to reset the results). On a continued run the target is left for after
    # the exclusions, so the first listed point is not found again.
    if {![llength $cex_loaded]} {
        prove -all {*}$prove_options
    } else {
        set cex_others {}
        foreach property [get_property_list] {
            if {$property ne $cex_target &&
                ![string match -nocase *assum* [zeta_property_field $property type]]} {
                lappend cex_others $property
            }
        }
        if {[catch {prove -property $cex_others {*}$prove_options} message]} {
            puts "zeta: prove -property on the other properties failed ($message); proving all of them without the exclusions"
            prove -all {*}$prove_options
        }
    }
    set cex_progress [zeta_cex_progress]
    zeta_write_results $results_dir $job

    set cex_total 0
    set cex_new 0
    set cex_stop ""
    if {[catch {
        foreach cex_point $cex_loaded {
            zeta_cex_exclude $cex_total {*}$cex_point $cex_radius
            incr cex_total
        }
        if {$cex_total} {
            puts "zeta: $cex_total point(s) from [file tail $cex_file] excluded"
            prove -property [list $cex_target] {*}$prove_options
        }
        while {1} {
            set cex_status [string tolower [string trim [zeta_property_field $cex_target status]]]
            if {$cex_status eq "proven"} {
                set cex_stop "proven: no trace that avoids the $cex_total listed point(s)[expr {$cex_radius ? " and the squares of $cex_radius raw step(s) around them" : ""}] fails the property"
                break
            } elseif {$cex_status eq "ar_cex"} {
                set cex_stop "status ar_cex: the trace is of an abstraction, not of the design, and was not read"
                break
            } elseif {$cex_status in {"" ? unprocessed processing error}} {
                set cex_stop "the property has no usable status ('$cex_status'): nothing is known about further counterexamples"
                break
            } elseif {$cex_status ne "cex"} {
                set cex_stop "status $cex_status: no further counterexample was found within the bound or time reached"
                break
            }
            if {$cex_new >= $cex_loop} {
                set cex_stop "the limit ZETA_CEX_LOOP=$cex_loop was reached with the property still failing"
                break
            }
            if {[catch {zeta_cex_read $cex_target} cex_point]} {
                set cex_stop "the trace could not be read: $cex_point"
                break
            }
            lassign $cex_point cex_sigma cex_t
            # A wrong read shows here: the point must be one that can fail,
            # and a new one.
            set cex_reason [zeta_cex_reject $cex_sigma $cex_t $cex_limits]
            if {$cex_reason eq "" && [dict exists $cex_seen $cex_point]} {
                set cex_reason "already excluded"
            }
            if {$cex_reason ne ""} {
                set cex_stop [format "the point read from the trace, 0x%08x 0x%08x, is %s" \
                    $cex_sigma $cex_t $cex_reason]
                break
            }
            zeta_cex_exclude $cex_total $cex_sigma $cex_t $cex_radius
            dict set cex_seen $cex_point 1
            set cex_line [format "0x%08x\t0x%08x" $cex_sigma $cex_t]
            set cex_out [open $cex_file a]
            puts $cex_out $cex_line
            close $cex_out
            append cex_text $cex_line "\n"
            incr cex_total
            incr cex_new
            puts [format "zeta: counterexample %d: sigma_raw 0x%08x t_raw 0x%08x" $cex_total $cex_sigma $cex_t]
            prove -property [list $cex_target] {*}$prove_options
        }
    } message]} {
        set cex_stop "error: $message"
    }
    # With both reductions above t=10 there is just one possible failing
    # sigma per height. A residual pass can follow solely from the exclusions.
    if {$assume_xi && $assume_symmetry && $t_lo >= 655360 && $cex_radius == 0 &&
        $cex_total == $t_hi - $t_lo + 1} {
        append cex_stop ". WARNING: every xi boundary point was excluded. No remaining request can violate the sigma tolerance. Recheck these rows at the original threshold"
    }
    puts "zeta: counterexample loop stopped: $cex_stop"
    puts "zeta: $cex_new new, $cex_total excluded in all, listed in $cex_file"

    # Bind the target status to the list used by this proof. A replaced
    # list of the same size must not inherit the status of the old one.
    if {[catch {
        set list_md5 [zeta_md5 $cex_file]
        set cex_in [open $cex_file r]
        set current_text [read $cex_in]
        close $cex_in
        if {$current_text ne $cex_text} {
            error "$cex_file changed during the proof"
        }
        if {![regexp {^[0-9a-f]{32}$} $list_md5]} { set list_md5 unavailable }
        if {$list_md5 eq "unavailable" || [lsearch -not -glob $cex_progress *=proven] >= 0} {
            set cex_stop "incomplete enumeration evidence: $cex_stop"
            puts "zeta: incomplete enumeration evidence ($cex_progress list_md5=$list_md5)"
        }
        set final [file join $results_dir $job.final.tsv]
        set out [open $final.[pid].tmp w]
        puts $out [join [list $job $cex_target \
            [zeta_property_field $cex_target status] \
            [zeta_property_field $cex_target min_length] \
            [zeta_property_field $cex_target time] \
            "exclusions=$cex_total" "new=$cex_new" [string range $cex_settings 2 end] \
            [string map [list "\t" " " "\n" " "] $cex_stop] \
            $cex_progress "list_md5=$list_md5"] "\t"]
        close $out
        file rename -force $final.[pid].tmp $final
    } message]} {
        puts "zeta: could not write [file join $results_dir $job.final.tsv]: $message"
    }
}
