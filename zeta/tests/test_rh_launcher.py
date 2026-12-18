"""Exercise the GUI launcher and counterexample report with Tcl command stubs."""

import hashlib
import os
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[1]


@pytest.mark.skipif(shutil.which("tclsh") is None, reason="requires Tcl")
@pytest.mark.parametrize(
    ("progress", "digest"), [("Proven", True), ("Undetermined", True), ("Proven", False)]
)
def test_rh_resumed_report(tmp_path: Path, progress: str, digest: bool) -> None:
    runner = tmp_path / "formal/em_compositional"
    runner.mkdir(parents=True)
    shutil.copy(REPO / "run_rh.tcl", tmp_path)
    shutil.copy(REPO / "formal/em_compositional/run.tcl", runner)
    for folder, files in (
        ("sim_build/zeta_formal", ["entries_released", "inv_np2", "bern"]),
        ("rtl/common/fn/tables", ["expln_w64_exp", "cexp_w64"]),
    ):
        (tmp_path / folder).mkdir(parents=True)
        for name in files:
            (tmp_path / folder / f"{name}.mem").touch()
    (runner / "rom_bind.tcl").write_text("""
        proc zeta_rom_bind_args {} {return {}}
        proc zeta_rom_bind_record {args} {}
        proc zeta_md5 {path} {
            if {![lindex $::argv 2]} {return ""}
            set cmd {import hashlib,sys; print(hashlib.md5(sys.stdin.buffer.read()).hexdigest())}
            return [exec [lindex $::argv 0] -c $cmd <$path 2>@1]
        }
    """)
    script = tmp_path / "gui.tcl"
    script.write_text("""
        set stale {
            ZETA_SIGMA_LO 32'h8000 ZETA_SIGMA_HI 32'h8000 ZETA_RESET_ZERO 1
            ZETA_ASSUME_MUL 1 ZETA_ELABORATE_OPTIONS -bbox_m ZETA_EM_M 2
            ZETA_SNAPSHOT old.sv ZETA_RH_PATH 1 ZETA_EXPECT_EM_M 2
            ZETA_ROM_BIND 0 ZETA_ROM_BIND_NO_MD5 1 ZETA_ROM_BIND_NO_VALUE_CHECK 1
        }
        array set ::env $stale
        set ::env(ZETA_T_LO) 32'h000e227d
        set ::env(ZETA_T_HI) 32'h000e227e
        set ::env(ZETA_RESULTS_DIR) results
        set ::env(ZETA_CEX_FILE) points.tsv
        rename clock original_clock
        foreach command {clock reset analyze elaborate report prove} { proc $command {args} {} }
        proc clear {args} {
            set ::excluded 0
            foreach {name expected} {
                ZETA_ELABORATE_OPTIONS {} ZETA_ROM_BIND 1
                ZETA_ROM_BIND_NO_MD5 0 ZETA_ROM_BIND_NO_VALUE_CHECK 0
            } {
                if {$::env($name) ne $expected} { error "inherited $name" }
            }
        }
        proc assume {args} {set ::excluded 1}
        proc get_property_list {} {
            return {
                top.request_progress.ap_request_order top.request_progress.ap_request_completes
                top.request_progress.ap_request_ready top.ap_result_has_request
                top.small_result.ap_small_implies_near_half
            }
        }
        proc get_property_info {flag property option field} {
            if {$field eq "type"} {return assert}
            if {$field ne "status"} {return 1}
            if {[string match *ap_small_implies_near_half $property]} {return proven}
            if {$::excluded} {return unprocessed}
            if {[string match *ap_request_completes $property]} {return [lindex $::argv 1]}
            return Proven
        }
        source run_rh.tcl
        set f [open points.tsv a]
        puts -nonewline $f "0x00008001 0x000e227d"
        close $f
        source run_rh.tcl
        if {!$::excluded} {error "missing exclusion"}
        set ::env(ZETA_T_HI) 32'h000e227c
        if {![catch {source run_rh.tcl}]} {error "accepted reversed window"}
        foreach {name value} $stale {
            if {$::env($name) ne $value} {error "did not restore $name"}
        }
        if {[info exists ::env(ZETA_KIND)]} {error "leaked ZETA_KIND"}
    """)
    subprocess.run(
        ["tclsh", str(script), sys.executable, progress, str(int(digest))],
        cwd=tmp_path,
        env={k: v for k, v in os.environ.items() if not k.startswith("ZETA_")},
        check=True,
    )
    report = tmp_path / "results/rh_l000e227d_h000e227e.final.tsv"
    fields = report.read_text().strip().split("\t")
    assert fields[2] == "proven"
    assert fields[5] == "exclusions=1"
    assert "sigma=0x00000001..0x0000ffff t=0x000e227d..0x000e227e" in fields[7]
    assert "em_m=50" in fields[7]
    assert "assume_mul=0 reset_zero=0" in fields[7]
    assert fields[8].startswith("proven:" if progress == "Proven" and digest else "incomplete")
    assert fields[9] == (
        f"ap_request_order=proven ap_request_completes={progress.lower()} "
        "ap_request_ready=proven ap_result_has_request=proven"
    )
    md5 = (
        hashlib.md5((tmp_path / "points.tsv").read_bytes()).hexdigest() if digest else "unavailable"
    )
    assert fields[10] == f"list_md5={md5}"
