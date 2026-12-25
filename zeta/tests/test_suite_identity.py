"""Exercise the real Tcl shard launcher with a stand-in for the proof engine."""

import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[1]
COMP = Path("formal/em_compositional")
NAME = "t000e227d_r1_s1_m2"
PLAN = COMP / "rh_path" / NAME
OUTPUT = Path("sim_build/zeta_compositional") / f"rh_path_{NAME}"


def launch(root: Path) -> str:
    if not shutil.which("tclsh"):
        pytest.skip("requires tclsh")
    env = {k: v for k, v in os.environ.items() if not k.startswith("ZETA_")}
    env["ZETA_PYTHON"] = sys.executable
    result = subprocess.run(
        ["tclsh", "run_rh_path.tcl"], cwd=root, env=env, text=True, capture_output=True
    )
    assert result.returncode == 0, result.stdout + result.stderr
    return result.stdout


def test_shards_require_the_same_proof_inputs(tmp_path: Path) -> None:
    root = tmp_path / "test checkout"
    plan = root / PLAN
    plan.mkdir(parents=True)
    for file in ("run_suite.tcl", "suite_identity.py"):
        shutil.copy(REPO / COMP / file, root / COMP / file)
    launcher = (REPO / "run_rh_path.tcl").read_text()
    for name, value in (("stage", "plan"), ("plan_shard", "each")):
        launcher, count = re.subn(rf"(?m)^    set {name} \S+$", f"    set {name} {value}", launcher)
        assert count == 1, name
    (root / "run_rh_path.tcl").write_text(launcher)
    (root / COMP / "run.tcl").write_text(
        "set job $::env(ZETA_JOB)\n"
        "set out [open [file join $::env(ZETA_RESULTS_DIR) $job.tsv] w]\n"
        'puts $out "$job\\ttop.ap_check\\tassert\\tproven\\t1\\t0"\n'
        "close $out\n"
    )
    (plan / "plan.tsv").write_text("plan 1\n")
    (plan / "jobs.tsv").write_text(
        "ZETA_KIND=e2e\tZETA_JOB=point\tZETA_SNAPSHOT=test.sv\nZETA_KIND=e2e\tZETA_JOB=walk\n"
    )
    (plan / "expected.tsv").write_text("point\tap_check\tpass\nwalk\tap_check\tpass\n")
    (root / "test.sv").write_text("snapshot 1\n")
    first, second = (root / OUTPUT / f"shard{k}of2" for k in (1, 2))
    assert launch(root).count(" starts ") == 2
    assert launch(root).count("finished before, skipped") == 2
    shutil.copytree(first, root / "old")
    (root / "test.sv").write_text("snapshot 2\n")
    assert launch(root).count(" starts ") == 2
    compare = [sys.executable, str(REPO / COMP / "summarize.py")]
    subprocess.run([*compare, first, second], check=True)
    mixed = subprocess.run([*compare, root / "old", second], text=True, capture_output=True)
    assert mixed.returncode == 3 and "suite.sha256 differs" in mixed.stderr

    # Same names, properties and number of jobs, now proving from reset.
    jobs = plan / "jobs.tsv"
    jobs.write_text(jobs.read_text().replace("\tZETA_SNAPSHOT=test.sv", ""))
    assert launch(root).count(" starts ") == 2
    (root / "run_rh_path.tcl").write_text(
        launcher.replace("set plan_reset_zero 0", "set plan_reset_zero 1")
    )
    assert launch(root).count(" starts ") == 2
    (first / "suite.sha256").unlink()
    assert subprocess.run([*compare, first, second]).returncode == 3
    assert launch(root).count(" starts ") == 1
