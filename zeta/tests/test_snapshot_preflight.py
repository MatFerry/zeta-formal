"""Farm preflight tests using committed state pins. No Jasper commands run."""

import argparse
import contextlib
import importlib
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

FORMAL = Path(__file__).resolve().parents[1] / "formal" / "em_compositional"
PLAN = "t000e227d_r1_s1_m2"
CERTS = FORMAL / "rh_certs" / PLAN
POINT = FORMAL / "rh_path" / PLAN / "snapshots" / "p00008001_000e227d_d200.sv"
LEGACY = FORMAL / "e2e" / "snapshots" / "first_zero_neighbor_d200.sv"


def run_check(script: str, *args: str) -> subprocess.CompletedProcess[str]:
    # The farm's archive check must work without site packages, in particular flint.
    return subprocess.run(
        [sys.executable, "-BS", FORMAL / script, *args], text=True, capture_output=True
    )


@pytest.mark.parametrize(
    ("snap", "mode", "em_m", "sigma", "t", "error"),
    [
        (LEGACY, "certificate", 50, 0x8001, 0xE227D, ""),
        (POINT, "point", 2, 0x8001, 0xE227D, ""),
        (LEGACY, "certificate", 50, 0x8002, 0xE227D, "dut.sigma_q"),
        (POINT, "point", 2, 0x8001, 0xE227C, "dut.t_fx_q"),
        (POINT, "point", 50, 0x8001, 0xE227D, "dut.m_q"),
        (POINT, "certificate", 2, 0x8001, 0xE227D, "offline_certificate.launched"),
    ],
)
def test_snapshot_pins(snap: Path, mode: str, em_m: int, sigma: int, t: int, error: str) -> None:
    check = run_check("check_snapshot.py", str(snap), str(sigma), str(t), str(em_m), mode)
    assert check.returncode == int(bool(error)), check.stderr
    assert error in check.stderr


def test_missing_mpf_height_rejected_even_when_fixed_height_matches(tmp_path: Path) -> None:
    damaged = tmp_path / POINT.name
    damaged.write_text(POINT.read_text().replace("dut.t_mpf_q", "dut.other"))
    check = run_check("check_snapshot.py", str(damaged), str(0x8001), str(0xE227D), "2", "point")
    assert check.returncode == 1
    assert "missing point snapshot pins: dut.t_mpf_q" in check.stderr


def test_tcl_rejects_another_snapshot_before_clear(tmp_path: Path) -> None:
    tclsh = shutil.which("tclsh")
    if not tclsh:
        pytest.skip("tclsh unavailable")
    here = tmp_path / "formal" / FORMAL.name
    here.mkdir(parents=True)
    for file in ("run.tcl", "rom_bind.tcl", "gen_jobs.py", "check_snapshot.py"):
        shutil.copy(FORMAL / file, here)
    # Only existence is checked before the request binding with ROM binding disabled.
    for directory, names in [
        ("sim_build/zeta_formal", ["entries_released", "inv_np2", "bern"]),
        ("rtl/common/fn/tables", ["expln_w64_exp", "cexp_w64"]),
    ]:
        (tmp_path / directory).mkdir(parents=True)
        for name in names:
            (tmp_path / directory / f"{name}.mem").touch()
    env = {k: v for k, v in os.environ.items() if not k.startswith("ZETA_")}
    env.update(
        ZETA_PYTHON=sys.executable,
        ZETA_KIND="e2e",
        ZETA_EM_M="2",
        ZETA_ROM_BIND="0",
        ZETA_SNAPSHOT=str(POINT),
        ZETA_SIGMA_LO="32'h00008001",
        ZETA_SIGMA_HI="32'h00008001",
        ZETA_T_LO="32'h000e227c",
        ZETA_T_HI="32'h000e227c",
    )
    run = subprocess.run(
        [tclsh],
        cwd=tmp_path,
        env=env,
        input="catch {source formal/em_compositional/run.tcl} msg\nputs $msg\n",
        capture_output=True,
        text=True,
        check=True,
    )
    assert "ZETA_SNAPSHOT request check failed" in run.stdout, run
    assert "dut.t_fx_q" in run.stdout


def test_unresolved_plan_preserves_previous_suite(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.syspath_prepend(str(FORMAL))
    planner = importlib.import_module("rh_cert_plan")
    monkeypatch.setattr(planner, "REPO", tmp_path)
    monkeypatch.setattr(planner.certs, "arb_precision", contextlib.nullcontext)
    monkeypatch.setattr(planner.certs, "arb_projections", lambda rectangle: (None, None))
    shutil.copy(FORMAL / "rh_path" / PLAN / "plan.tsv", tmp_path)
    out = tmp_path / "previous"
    out.mkdir()
    (out / "jobs.tsv").write_text("previous suite\n")
    args = argparse.Namespace(path_plan=tmp_path, out_dir=out, precision=128)
    with pytest.raises(planner.CertError, match="no certificate for"):
        planner.build(args)
    assert (out / "jobs.tsv").read_text() == "previous suite\n"


def test_incomplete_suite_fails_even_with_consistent_manifests(tmp_path: Path) -> None:
    check = run_check("rh_cert_plan.py", "check", "--dir", str(CERTS))
    assert check.returncode == 0, check.stderr
    payload = json.loads((CERTS / "certificates.json").read_text())
    first = payload["points"][0]
    first.update(candidate=None, rtl_check=None, snapshot=None, snapshot_md5=None)
    (tmp_path / "certificates.json").write_text(json.dumps(payload))
    # Older plans silently skipped unresolved starts when writing both manifests.
    first_row, *remaining = (CERTS / "jobs.tsv").read_text().splitlines(keepends=True)
    job = dict(item.split("=", 1) for item in first_row.split("\t"))["ZETA_JOB"]
    (tmp_path / "jobs.tsv").write_text("".join(remaining))
    expected = (CERTS / "expected.tsv").read_text().splitlines(keepends=True)
    (tmp_path / "expected.tsv").write_text(
        "".join(line for line in expected if not line.startswith(f"{job}\t"))
    )
    check = run_check("rh_cert_plan.py", "check", "--dir", str(tmp_path))
    assert check.returncode == 1
    assert f"missing certificate for {first['sigma_raw']} {first['t_raw']}" in check.stderr
