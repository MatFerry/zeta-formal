"""The first-zero box at 2^-14. A small off-line value need not be zero."""

import hashlib
import importlib
from dataclasses import replace
from pathlib import Path

import mpmath as mp
import pytest

from zetafpga.golden import mpfloat as mf
from zetafpga.golden import zeta_em
from zetafpga.kernel.em_setup import build_program, mpf_from_real

FORMAL = Path(__file__).resolve().parents[1] / "formal" / "em_compositional"
PLAN = FORMAL / "rh_path" / "t000e227d_r1_s1_m2" / "plan.tsv"
MISSED = (0x8005, 0xE227E)


@pytest.mark.parametrize(
    ("terms", "real", "imag", "small"),
    [
        (2, 0x0FFFF2F57D1130E0787FE4, 0x0FFFF1916D232864280D10, False),
        (3, 0x0FFFF2F56FA9CFFE53A147, 0x0FFFF19147DF59508F7786, True),
        (50, 0x0FFFF2F56F97384BBCFAA4, 0x0FFFF19147DA08B3E4125D, True),
    ],
)
def test_missed_point(
    terms: int, real: int, imag: int, small: bool, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Match the bound-ROM replay, also exercised in the cocotb smoke test."""
    monkeypatch.syspath_prepend(str(FORMAL))
    jobs = importlib.import_module("gen_jobs")
    sigma, t = MISSED
    fmt = mf.Format(limbs=1)
    with mp.workprec(208):
        full = build_program(mpf_from_real(mp.mpf(sigma) / 65536, fmt), t << 16, fmt)
        assert (full.n, full.m) == (42, 50)
        program = replace(full, m=terms, bern=full.bern[:terms])
        z_re, z_im, ovf, unf = zeta_em.zeta_em(program)
    assert not (ovf or unf)
    assert (mf.pack(z_re, fmt), mf.pack(z_im, fmt)) == (real, imag)
    assert jobs.below_eps(real, imag, -14) is small


def test_arb_first_zero_box(monkeypatch: pytest.MonkeyPatch) -> None:
    """Every off-line grid point is nonzero. The M=2 list misses one small value."""
    flint = pytest.importorskip("flint")
    monkeypatch.syspath_prepend(str(FORMAL))
    plan = importlib.import_module("rh_path_plan")
    box = plan.box_settings(0xE227D, 1, 1, 2)
    settings, starts, _ = plan.read_plan(PLAN)
    assert settings == plan.settings_line(box, "2523cbc6e79852ab40ae7c3c68af6bf5")
    points = [p for p in plan.box_points(box) if p[0] != 0x8000]
    assert len(points) == 272
    small = set()
    with flint.ctx.workprec(160):
        eps = flint.arb((1, -14))
        for sigma, t in points:
            z = flint.acb(flint.arb((sigma, -16)), flint.arb((t, -16))).zeta()
            assert abs(z) > 0
            if abs(z) < eps:
                small.add((sigma, t))
            else:
                assert abs(z) >= eps, "Arb could not decide the strict comparison"
    assert len(small) == 70 and len(starts) == 69
    assert set(starts) == small - {MISSED}


def test_continuous_first_zero_band(monkeypatch: pytest.MonkeyPatch) -> None:
    pytest.importorskip("flint")
    monkeypatch.syspath_prepend(str(FORMAL))
    band = importlib.import_module("first_zero_band")
    # Keep the numerical rectangle and subdivision aligned with LocalBox.lean.
    assert (band.T - band.RADIUS, band.T + band.RADIUS, band.CELLS) == (926325, 926341, 128)
    assert band.check_band() > 0


def test_final_requires_unexcluded_progress_and_exact_list(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.syspath_prepend(str(FORMAL))
    plan = importlib.import_module("rh_path_plan")
    box = plan.box_settings(0xE227D, 1, 1, 2)
    cex = tmp_path / "test.cex.tsv"
    settings = (
        "eps_exp=-14 eps1_exp=-16 symmetry=0 em_m=2 radius=0 "
        "sigma=0x00007ff8..0x00008008 t=0x000e2275..0x000e2285 "
        "rom=abc assume_mul=0 reset_zero=0"
    )
    cex.write_text(f"# settings: {settings}\n0x8001\t0xe227d\n")
    points, header, digest = plan.read_cex_list(cex, box, "abc")
    assert len(points) == 1 and digest == hashlib.md5(cex.read_bytes()).hexdigest()
    final = tmp_path / "test.final.tsv"
    status = (
        "test\ttop.ap_small_implies_near_half\tproven\t1\t1\texclusions=1\tnew=1\t"
        f"settings: {settings}\tproven: no trace remains"
    )
    progress = (
        "ap_request_order=proven ap_request_completes=proven "
        "ap_request_ready=proven ap_result_has_request=proven"
    )
    report = f"{status}\t{progress}\tlist_md5={digest}"
    final.write_text(report)
    assert plan.read_final(final, header, 1, False, digest)[1]
    for partial in (
        status,
        report.replace("completes=proven", "completes=undetermined"),
        report.replace("proven:", "error:"),
    ):
        final.write_text(partial)
        with pytest.raises(plan.PlanError, match="missing"):
            plan.read_final(final, header, 1, False, digest)
        desc, complete = plan.read_final(final, header, 1, True, digest)
        assert not complete and desc.startswith("INCOMPLETE")
    final.write_text(report)
    cex.write_text(cex.read_text().replace("0x8001", "0x8002"))
    points, header, digest = plan.read_cex_list(cex, box, "abc")
    with pytest.raises(plan.PlanError, match="list digest mismatch"):
        plan.read_final(final, header, len(points), True, digest)


def test_adaptive_cover_requires_both_children(monkeypatch: pytest.MonkeyPatch) -> None:
    pytest.importorskip("flint")
    monkeypatch.syspath_prepend(str(FORMAL))
    band = importlib.import_module("adaptive_band")
    with pytest.raises(ValueError, match="unresolved"):
        band.check_tree(limit=0)
    leaves, bound = band.check_tree()
    assert bound > 0 and len(leaves) > 1
    sva = band.render_sva(leaves)
    assert sva.count("assign hit[") == len(leaves)
    assert "ap_no_gap:" in sva and "ap_no_overlap:" in sva
    with pytest.raises(ValueError, match="uncovered"):
        band.render_sva(leaves[1:])
    with pytest.raises(ValueError, match="overlap"):
        band.render_sva([*leaves, leaves[0]])
