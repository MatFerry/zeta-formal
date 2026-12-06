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

# The md5 of a file in lower-case hex, or "" when no md5 tool answers.
proc zeta_md5 {path} {
    if {![catch {package require md5}]} {
        return [string tolower [md5::md5 -hex -file $path]]
    } elseif {![catch {exec md5sum $path} answer]} {
        return [lindex $answer 0]
    } elseif {![catch {exec md5 -q $path} answer]} {
        return [string trim $answer]
    }
    return ""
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
cd [file normalize [file join [file dirname [info script]] ../..]]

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
        # counterexample in the box must end on.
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
        } else {
            foreach name {ZETA_PATH_STEPS ZETA_PATH_CANDIDATE_T} {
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
        }
        set eps_exp [zeta_int_env ZETA_EPS_EXP -16]
        lappend defines "+define+ZETA_EPS_EXP=$eps_exp"
        lappend defines "+define+ZETA_EPS_FROM_RE_ONEHALF_EXP=[zeta_int_env ZETA_EPS_FROM_RE_ONEHALF_EXP $eps_exp]"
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
        set em_m [zeta_int_env ZETA_EM_M 50]
        if {$em_m < 1 || $em_m > 50} {
            error "ZETA_EM_M must be between 1 and 50, got '$em_m'"
        }
        if {$em_m != 50} {
            foreach name {ZETA_EXPECT_RE ZETA_EXPECT_IM ZETA_BOX_EXPECT_RE ZETA_BOX_EXPECT_IM} {
                if {[zeta_env $name ""] ne ""} {
                    error "$name was made with ZETA_EM_M=50; unset it or use ZETA_EM_M=50"
                }
            }
        }
        lappend defines +define+ZETA_EM_M=$em_m
        lappend extra_sources formal/euler_maclaurin/mpf_magnitude.sv $here/e2e/zeta_em_e2e.sv
        # ZETA_ROM_BIND (default 1): the tables of the harness and of the npow
        # unit come from the constants of sim_build/zeta_formal/rom_bind.sv,
        # bound into the design, instead of the initial $readmemh loads, which
        # JasperGold on the farm read as zero. The file is written by
        # formal/em_compositional/rom_bind.py from the .mem files and lists
        # their md5; a table changed since is refused.
        set rom_bind [zeta_int_env ZETA_ROM_BIND 1]
        if {$rom_bind ni {0 1}} {
            error "ZETA_ROM_BIND must be 0 or 1, got '$rom_bind'"
        }
        if {$rom_bind} {
            set rom_bind_file sim_build/zeta_formal/rom_bind.sv
            if {![file isfile $rom_bind_file]} {
                error "Missing $rom_bind_file. Run python3 formal/em_compositional/rom_bind.py first."
            }
            set rom_bind_fh [open $rom_bind_file r]
            set rom_bind_head [read $rom_bind_fh 4096]
            close $rom_bind_fh
            set rom_bind_tables [regexp -all -inline -line {^// table (\S+) md5 ([0-9a-f]{32}) rows \d+$} $rom_bind_head]
            if {![llength $rom_bind_tables]} {
                error "$rom_bind_file lists no tables; regenerate it with formal/em_compositional/rom_bind.py"
            }
            foreach {match table table_md5} $rom_bind_tables {
                if {![file isfile $table]} {
                    error "Missing $table, listed in $rom_bind_file. Run python3 formal/euler_maclaurin/gen_tables.py first."
                }
                set now_md5 [zeta_md5 $table]
                if {$now_md5 eq ""} {
                    puts "zeta: could not compute the md5 of $table; check by hand that it is $table_md5"
                } elseif {$now_md5 ne $table_md5} {
                    error "$table (md5 $now_md5) has changed since $rom_bind_file was written (md5 $table_md5). Rerun python3 formal/em_compositional/rom_bind.py."
                }
            }
            lappend defines +define+ZETA_ROM_BIND=1
            lappend extra_sources $rom_bind_file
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

puts "zeta job $job (kind $kind): $defines"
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
prove -all {*}$prove_options

# ---- results -----------------------------------------------------------------
# One line per property: job, property, type, status, trace length, time.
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
if {[catch {report} message]} {
    puts "zeta: report failed: $message"
}
if {[catch {report -csv -include_type -file [file join $results_dir $job.csv] -force} message]} {
    puts "zeta: report -csv failed: $message"
}
