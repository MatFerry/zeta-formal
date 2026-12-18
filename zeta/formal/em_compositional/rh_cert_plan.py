"""Certificates that zeta is not zero at the counterexamples of a path plan.

    python3 formal/em_compositional/rh_cert_plan.py plan [--path-plan DIR]
        [--word-proof snapshot|reset] [--snapshot-depth 200] [--parallel 2]
        [--precision 128] [--out-dir DIR] [--reuse-snapshots]
    python3 formal/em_compositional/rh_cert_plan.py check [--dir DIR] [--reevaluate]

The RH property ap_small_implies_near_half fails at grid points next to a
zero: off the line, |zeta| below 2^eps_exp. A path plan (rh_path_plan.py)
lists those points of a box as its starts, with the RTL word at each. The
oracle walk explains each one by a Newton walk to the line. This script
gives each one a certificate instead, the off-line certificate of
gen_offline_certs.py on a tile of one grid point:

  1. Arb (python-flint) encloses Re zeta and Im zeta at the exact point. The
     component with the larger margin gives a window [lo, hi] of Z64 words
     around its enclosure and a bound E with E < lo, so that every value in
     the window is within E of zeta and none is zero (Candidate.validate).
     This is trusted Arb arithmetic, not a machine-checked proof.
  2. A JasperGold job per point proves that the RTL component lies in that
     window (ap_offline_rtl_enclosure) and exceeds E (ap_offline_excludes_zero),
     with the other certificate-mode assertions of the e2e harness.

Together: zeta is not zero at the point, and the RTL agrees with it to
within E.

The same directory also certifies the sign change of Hardy's Z on the line
sigma = 1/2 inside the box. Arb computes Z(t) = Re(exp(i theta(t)) zeta(1/2
+ it)) at each grid height of the plan's t range, and the consecutive pairs
whose enclosures have opposite signs are kept (at the first zero one pair,
0xe227d and 0xe227e). Each of their two points gets a window on BOTH
components of zeta, and Arb checks that every value pair in the two windows
rotates to a Z of the certified sign. Four on-line jobs (ZETA_CERT_ON_LINE)
then prove the RTL inside each window, so the hardware's own zeta changes
the sign of Z between the two heights. By Zeta.exists_zeta_zero_of_hardyZ_
sign_change (lean_hardy/HardyZ.lean) the true Z, whose signs Arb gives, has a
zero strictly between them, hence a zero of zeta on the line. Before writing
any jobs we check that each RTL word (from Verilator) lies inside its window.

--word-proof snapshot (default) starts each job from a simulated state
--snapshot-depth cycles before the result, as the snapshot jobs of a path
plan do, but in the certificate mode (one request, e2e/state_regs.txt):
run_point.sh simulates the point alone with a VCD, its word must equal the
plan's, and sim/trace_snapshot.py pins the state. The cycles before the
snapshot are simulation, not proof. --word-proof reset writes from-reset
jobs instead; they leave ZETA_RESET_ZERO to the session, so the reset-zero
pilot can use them.

Writes <out-dir> (default formal/em_compositional/rh_certs/<plan name>/):
certificates.json (the plan's md5, each point with its Arb enclosure,
candidate, RTL pre-check and snapshot md5), jobs.tsv, expected.tsv and
snapshots/. run_rh_path.tcl stage certs runs it. check verifies a written
directory against the plan, the archived enclosures (--reevaluate: fresh
Arb, which needs python-flint; plan always does) and each snapshot's header,
pinned request and md5. --reuse-snapshots requires the same pinned request,
word, depth, M, mode, state list and bern.mem. The header does not identify
the RTL revision, so do not reuse across an RTL change.

An unresolved start makes both plan and check fail. The manifest must cover
all listed starts, even when reusing an existing snapshot directory.
Exit status: 0 done, 1 an inconsistency (named), 2 usage or missing input.
"""

from __future__ import annotations

import argparse
import contextlib
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from fractions import Fraction
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
sys.path.insert(0, str(HERE))
import check_snapshot  # noqa: E402
import gen_offline_certs as certs  # noqa: E402
import rh_path_plan as paths  # noqa: E402

Point = tuple[int, int]
Word = tuple[int, int, int, int]
Record = dict[str, Any]

SCHEMA = 3
CERT_ROOT = HERE / "rh_certs"
STATE_CERT = HERE / "e2e" / "state_regs.txt"
LOW_BITS = (1 << (certs.WIDTH + certs.EXPW)) - 1
SIGN_BIT = certs.WIDTH + certs.EXPW
ZERO_BIT = SIGN_BIT + 1
SPECIAL_BIT = SIGN_BIT + 2
SNAP_PROPERTIES = (("ap_snapshot_matches_sim", "pass"), ("cp_snapshot_result", "covered"))


class CertError(Exception):
    pass


def rtl_check(word: Word, candidate: certs.Candidate) -> Record:
    """The harness's certificate assertions on the plan's RTL word, in exact arithmetic."""
    z_re, z_im, ovf, unf = word
    component = (z_re, z_im)[candidate.component]
    finite = (
        not (component >> SPECIAL_BIT & 1)
        and not (component >> ZERO_BIT & 1)
        and component >> (certs.WIDTH - 1) & 1
    )
    negative = bool(component >> SIGN_BIT & 1)
    value = certs.mpf_value(component & LOW_BITS) if finite else None
    lo, hi, error = map(certs.mpf_value, (candidate.rtl_lo, candidate.rtl_hi, candidate.error))
    passes = (
        value is not None
        and not ovf
        and not unf
        and negative == candidate.negative
        and lo <= value <= hi
        and value > error
    )
    return {
        "component_word": certs.word_literal(component),
        "flags_clear": not ovf and not unf,
        "passes": bool(passes),
        "value": None if value is None else float(-value if negative else value),
    }


def word_of(words: dict[Point, Word], point: Point) -> Word:
    if point not in words:
        raise CertError(f"0x{point[0]:08x} 0x{point[1]:08x} has no word in the plan")
    return words[point]


def snapshot_problem(snap: Path, point: Point, word: Word, em_m: int, depth: int) -> str:
    """Why a snapshot file is not the one this point needs, or "" when it is."""
    if not snap.is_file():
        return "missing"
    text = snap.read_text(encoding="ascii")
    try:
        check_snapshot.validate_pins(text, *point, em_m, "certificate")
    except ValueError as error:
        return str(error)
    head = text[:4096]
    found = paths.SNAP_RESULT.search(head)
    if not found or (found[1], found[2]) != (
        paths.word_literal(word[0]),
        paths.word_literal(word[1]),
    ):
        return "records another word"
    state_md5 = hashlib.md5(STATE_CERT.read_bytes()).hexdigest()
    for line in (
        f"// ZETA_EM_M={em_m}\n",
        "// ZETA_SNAPSHOT_MODE=certificate\n",
        f"// State list {STATE_CERT.name} (md5 {state_md5}).\n",
    ):
        if line not in head:
            return f"lacks the header line {line.strip()!r}"
    if f"// the first result follows {depth} edges later" not in head:
        return f"is not {depth} cycles before the result"
    bern = REPO / "sim_build" / "zeta_formal" / "bern.mem"
    if bern.is_file() and f"(md5 {hashlib.md5(bern.read_bytes()).hexdigest()})" not in head:
        return "pins another bern.mem"
    return ""


def arb_fraction(bound: Any) -> Fraction:
    mantissa, exponent = bound.man_exp()
    return Fraction(int(mantissa)) * certs.power_of_two(int(exponent))


def hardy_theta(t_raw: int) -> Any:
    from flint import acb, arb

    t = arb((t_raw, -certs.FRAC))
    return acb(arb((1, -2)), t / 2).lgamma().imag - t / 2 * arb.pi().log()


def hardy_z(t_raw: int) -> tuple[Fraction, Fraction]:
    """Arb enclosure of Hardy's Z(t) at sigma = 1/2, as exact dyadic bounds."""
    from flint import acb, arb

    zeta = acb(arb((1, -1)), arb((t_raw, -certs.FRAC))).zeta()
    rotated = acb(0, hardy_theta(t_raw)).exp() * zeta
    if not rotated.imag.contains(0):
        raise CertError(f"exp(i theta) zeta is not real at t_raw 0x{t_raw:08x}: wrong theta")
    return arb_fraction(rotated.real.lower()), arb_fraction(rotated.real.upper())


def z_over_windows(t_raw: int, windows: list[certs.Interval]) -> tuple[Fraction, Fraction]:
    """Bounds of cos(theta) x - sin(theta) y over the box of the two signed windows.

    Linear in x and y, so its range is set by the four corners; each corner
    is evaluated in Arb with theta's enclosure, and the outer bounds taken."""
    from flint import arb

    theta = hardy_theta(t_raw)
    cos, sin = theta.cos(), theta.sin()

    def value(q: Fraction) -> Any:
        return arb(q.numerator) / arb(q.denominator)

    corners = [cos * value(x) - sin * value(y) for x in windows[0] for y in windows[1]]
    return (
        min(arb_fraction(c.lower()) for c in corners),
        max(arb_fraction(c.upper()) for c in corners),
    )


def signed_window(candidate: certs.Candidate) -> tuple[Fraction, Fraction]:
    lo, hi = certs.mpf_value(candidate.rtl_lo), certs.mpf_value(candidate.rtl_hi)
    return (-hi, -lo) if candidate.negative else (lo, hi)


def make_snapshot(
    point: Point,
    word: Word,
    candidate: certs.Candidate,
    em_m: int,
    depth: int,
    out: Path,
    on_line: bool = False,
) -> None:
    """Simulate the point alone in the certificate mode and pin its state depth cycles back."""
    sigma, t = point
    with tempfile.TemporaryDirectory(prefix="zeta_cert_snap_") as work:
        vcd = Path(work) / "point.vcd"
        if any(c.isspace() or c == '"' for c in str(vcd)):
            raise CertError(
                f"the temporary directory {work} has a space; set TMPDIR to a path without one"
            )
        env = {
            **paths.sim_env(),
            "ZETA_EM_M": str(em_m),
            "ZETA_ROM_BIND": "1",
            "ZETA_CERTIFY_OFFLINE": "1",
            "ZETA_CERT_COMPONENT": str(candidate.component),
            "ZETA_CERT_NEGATIVE": str(int(candidate.negative)),
            "ZETA_CERT_RTL_LO": certs.word_literal(candidate.rtl_lo),
            "ZETA_CERT_RTL_HI": certs.word_literal(candidate.rtl_hi),
            "ZETA_CERT_ERROR": certs.word_literal(candidate.error),
            "ZETA_CERT_ON_LINE": "1" if on_line else "0",
            "ZETA_SIM_VCD": str(vcd),
            "ZETA_SIM_BUILD": str(Path(work) / "build"),
        }
        run = subprocess.run(
            ["bash", str(HERE / "sim" / "run_point.sh"), f"{sigma:08x}", f"{t:08x}"],
            cwd=REPO,
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        # Status 3: an assertion fired. Only the RH property may, at a
        # counterexample; a certificate assertion must hold here, since the
        # word passed the pre-check.
        fired = [
            line
            for line in run.stdout.splitlines()
            if "%Error" in line and "Assertion failed" in line
        ]
        if run.returncode not in (0, 3) or any(
            "ap_small_implies_near_half" not in line for line in fired
        ):
            raise CertError(
                f"run_point.sh for 0x{sigma:08x} 0x{t:08x} stopped with status "
                f"{run.returncode}:\n{(run.stderr or run.stdout)[-2000:]}"
            )
        results = [m for m in map(paths.RESULT.match, run.stdout.splitlines()) if m]
        if len(results) != 1:
            raise CertError(
                f"the certificate run of 0x{sigma:08x} 0x{t:08x} printed {len(results)} results"
            )
        m = results[0]
        alone = (int(m[1], 16), int(m[2], 16), int(m[4]), int(m[5]))
        if alone != word:
            raise CertError(f"0x{sigma:08x} 0x{t:08x} alone gives another word than in the plan")
        snap = subprocess.run(
            [
                sys.executable,
                str(HERE / "sim" / "trace_snapshot.py"),
                str(vcd),
                "--before-result",
                str(depth),
                "--state",
                str(STATE_CERT),
                "--out",
                str(out),
            ],
            cwd=REPO,
            capture_output=True,
            text=True,
            check=False,
        )
        if snap.returncode != 0:
            raise CertError(
                f"trace_snapshot.py for 0x{sigma:08x} 0x{t:08x} failed:\n"
                f"{(snap.stderr or snap.stdout)[-2000:]}"
            )
    problem = snapshot_problem(out, point, word, em_m, depth)
    if problem:
        raise CertError(f"{out} {problem}")


def manifest(
    name: str, em_m: int, records: list[Record], word_proof: str, depth: int
) -> tuple[str, str]:
    jobs = []
    expected: list[str] = []
    for record in records:
        sigma, t = int(record["sigma_raw"], 16), int(record["t_raw"], 16)
        candidate = certs.Candidate.from_archive(record["candidate"])
        on_line = record.get("kind") == "sign"
        job = (
            f"sign_{name}_p{sigma:08x}_{t:08x}_{('re', 'im')[candidate.component]}"
            if on_line
            else f"cert_{name}_p{sigma:08x}_{t:08x}"
        ) + (f"_d{depth}" if word_proof == "snapshot" else "")
        options = {
            "ZETA_KIND": "e2e",
            "ZETA_JOB": job,
            "ZETA_CERTIFY_OFFLINE": "1",
            "ZETA_SIGMA_LO": f"32'h{sigma:08x}",
            "ZETA_SIGMA_HI": f"32'h{sigma:08x}",
            "ZETA_T_LO": f"32'h{t:08x}",
            "ZETA_T_HI": f"32'h{t:08x}",
            "ZETA_CERT_COMPONENT": str(candidate.component),
            "ZETA_CERT_NEGATIVE": str(int(candidate.negative)),
            "ZETA_CERT_RTL_LO": certs.word_literal(candidate.rtl_lo),
            "ZETA_CERT_RTL_HI": certs.word_literal(candidate.rtl_hi),
            "ZETA_CERT_ERROR": certs.word_literal(candidate.error),
            "ZETA_EM_M": str(em_m),
            "ZETA_ASSUME_MUL": "0",
        }
        if on_line:
            options["ZETA_CERT_ON_LINE"] = "1"
        expect = [(p, "pass") for p in certs.PASS_PROPERTIES] + [
            (p, "covered") for p in certs.COVER_PROPERTIES
        ]
        if word_proof == "snapshot":
            # A snapshot needs the free registers JasperGold leaves after its
            # reset (README, "Starting from a simulated state").
            options["ZETA_RESET_ZERO"] = "0"
            options["ZETA_SNAPSHOT"] = record["snapshot"]
            expect += list(SNAP_PROPERTIES)
        jobs.append("\t".join(f"{k}={v}" for k, v in options.items()) + "\n")
        expected.extend(f"{job}\t{p}\t{o}\n" for p, o in expect)
    return "".join(jobs), "".join(expected)


def plan_inputs(path_plan: Path) -> tuple[str, dict[str, str], list[Point], dict[Point, Word], str]:
    plan_file = path_plan / "plan.tsv"
    if not plan_file.is_file():
        raise FileNotFoundError(f"no plan.tsv in {path_plan}")
    settings, starts, words = paths.read_plan(plan_file)
    fields = dict(item.split("=", 1) for item in settings.split())
    return settings, fields, starts, words, hashlib.md5(plan_file.read_bytes()).hexdigest()


def sign_change_records(
    fields: dict[str, str], words: dict[Point, Word]
) -> tuple[list[Record], list[Record]]:
    """Consecutive on-line heights of the plan's t range where Arb's Z changes sign."""
    t_lo, t_hi = (int(v, 16) for v in fields["t"].split(".."))
    signs = {}
    for t_raw in range(t_lo, t_hi + 1):
        lo, hi = hardy_z(t_raw)
        signs[t_raw] = (-1 if hi < 0 else 1 if lo > 0 else 0, lo, hi)
    pairs, records = [], []
    for t_a in range(t_lo, t_hi):
        sa, sb = signs[t_a][0], signs[t_a + 1][0]
        if sa == 0 or sb == 0 or sa == sb:
            continue
        pair: Record = {"t_a": f"0x{t_a:08x}", "t_b": f"0x{t_a + 1:08x}", "points": []}
        for key, t_raw in (("z_a", t_a), ("z_b", t_a + 1)):
            pair[key] = [str(signs[t_raw][1]), str(signs[t_raw][2])]
            point = (certs.SIGMA_HALF, t_raw)
            projections = certs.arb_projections(certs.Rectangle(point[0], point[0], t_raw, t_raw))
            candidates = []
            for component, only in enumerate(((projections[0], None), (None, projections[1]))):
                candidate = certs.choose_candidate(only)
                if candidate is None:
                    raise CertError(
                        f"no {certs.COMPONENTS[component]} window at 0x8000 0x{t_raw:08x}"
                    )
                candidates.append(candidate)
            z_lo, z_hi = z_over_windows(t_raw, [signed_window(c) for c in candidates])
            if not (z_hi < 0 if signs[t_raw][0] < 0 else z_lo > 0):
                raise CertError(f"the windows at 0x8000 0x{t_raw:08x} do not fix the sign of Z")
            pair["points"].append(
                {"t_raw": f"0x{t_raw:08x}", "z_over_windows": [str(z_lo), str(z_hi)]}
            )
            for candidate in candidates:
                records.append(
                    {
                        "kind": "sign",
                        "sigma_raw": f"0x{point[0]:08x}",
                        "t_raw": f"0x{t_raw:08x}",
                        "analytic_projections_dyadic": {
                            n: certs.interval_archive(projections[i])
                            for i, n in enumerate(certs.COMPONENTS)
                        },
                        "candidate": candidate.archived(),
                        "rtl_check": rtl_check(word_of(words, point), candidate),
                        "snapshot": None,
                        "snapshot_md5": None,
                    }
                )
        pairs.append(pair)
    if not pairs:
        straddle = [f"0x{t:08x}" for t in range(t_lo, t_hi + 1) if signs[t][0] == 0]
        raise CertError(
            "no sign change of Z on the line in the plan's t range"
            + (f"; Z encloses 0 at {', '.join(straddle)} (raise --precision)" if straddle else "")
            + ": nothing written"
        )
    return pairs, records


def build(args: argparse.Namespace) -> int:
    path_plan = args.path_plan.resolve()
    try:
        plan_rel = path_plan.relative_to(REPO)
    except ValueError:
        raise CertError(
            f"--path-plan must be inside {REPO}: certificates.json records it relative to zeta/"
        ) from None
    settings, fields, starts, words, plan_md5 = plan_inputs(path_plan)
    em_m = int(fields["em_m"])
    name = path_plan.name
    out_dir = (args.out_dir or CERT_ROOT / name).resolve()
    try:
        out_dir.relative_to(REPO)
    except ValueError:
        raise CertError(
            f"--out-dir must be inside {REPO}: snapshot paths are relative to zeta/"
        ) from None
    records: list[Record] = []
    with certs.arb_precision(args.precision) as flint_version:
        for point in starts:
            rectangle = certs.Rectangle(point[0], point[0], point[1], point[1])
            projections = certs.arb_projections(rectangle)
            candidate = certs.choose_candidate(projections)
            if candidate is None:
                raise CertError(
                    f"no certificate for 0x{point[0]:08x} 0x{point[1]:08x} at "
                    f"{args.precision} bits; increase --precision or inspect the point"
                )
            record: Record = {
                "sigma_raw": f"0x{point[0]:08x}",
                "t_raw": f"0x{point[1]:08x}",
                "analytic_projections_dyadic": {
                    n: certs.interval_archive(projections[i])
                    for i, n in enumerate(certs.COMPONENTS)
                },
                "candidate": candidate.archived(),
                "rtl_check": rtl_check(word_of(words, point), candidate),
                "snapshot": None,
                "snapshot_md5": None,
            }
            records.append(record)
        sign_change, sign_records = sign_change_records(fields, words)
    records.extend(sign_records)
    failing = [r for r in records if not r["rtl_check"]["passes"]]
    if failing:
        listed = ", ".join(f"{r['sigma_raw']} {r['t_raw']}" for r in failing[:5])
        raise CertError(
            f"{len(failing)} plan word(s) outside their certificate window, first {listed}: "
            "the simulated RTL already fails there; nothing written"
        )

    # The three index files go together, after the slow part.
    out_dir.mkdir(parents=True, exist_ok=True)
    for old in ("certificates.json", "jobs.tsv", "expected.tsv"):
        (out_dir / old).unlink(missing_ok=True)
    snap_dir = out_dir / "snapshots"
    if args.word_proof == "snapshot":
        from concurrent.futures import ThreadPoolExecutor, as_completed

        snap_dir.mkdir(exist_ok=True)
        for r in records:
            part = (
                f"_{('re', 'im')[certs.COMPONENTS.index(r['candidate']['component'])]}"
                if r.get("kind") == "sign"
                else ""
            )
            r["snapshot"] = str(
                (
                    snap_dir
                    / f"p{r['sigma_raw'][2:]}_{r['t_raw'][2:]}{part}_d{args.snapshot_depth}.sv"
                ).relative_to(REPO)
            )

        def point_of(r: Record) -> Point:
            return int(r["sigma_raw"], 16), int(r["t_raw"], 16)

        build_list = []
        for r in records:
            point = point_of(r)
            if not args.reuse_snapshots or snapshot_problem(
                REPO / r["snapshot"], point, word_of(words, point), em_m, args.snapshot_depth
            ):
                build_list.append(r)
        print(
            f"{len(records)} certificate snapshot(s), {args.snapshot_depth} cycles before result; "
            f"{len(records) - len(build_list)} reused, {len(build_list)} to simulate:",
            flush=True,
        )
        done = 0
        with ThreadPoolExecutor(max_workers=args.parallel) as pool:
            futures = {
                pool.submit(
                    make_snapshot,
                    point_of(r),
                    word_of(words, point_of(r)),
                    certs.Candidate.from_archive(r["candidate"]),
                    em_m,
                    args.snapshot_depth,
                    REPO / r["snapshot"],
                    r.get("kind") == "sign",
                ): r
                for r in build_list
            }
            try:
                for future in as_completed(futures):
                    future.result()
                    done += 1
                    print(
                        f"  snapshot {done}/{len(build_list)}: "
                        f"{Path(futures[future]['snapshot']).name}",
                        flush=True,
                    )
            except BaseException:
                pool.shutdown(wait=True, cancel_futures=True)
                raise
        for r in records:
            r["snapshot_md5"] = hashlib.md5((REPO / r["snapshot"]).read_bytes()).hexdigest()
        keep = {REPO / r["snapshot"] for r in records}
        for stale in snap_dir.glob("p*_*_d*.sv"):
            if stale not in keep:
                stale.unlink()
    elif snap_dir.is_dir():
        for stale in snap_dir.glob("p*_*_d*.sv"):
            stale.unlink()

    payload = {
        "schema_version": SCHEMA,
        "path_plan": str(plan_rel),
        "path_plan_md5": plan_md5,
        "path_plan_settings": settings,
        "em_m": em_m,
        "arb_python_flint_version": flint_version,
        "arb_precision_bits": args.precision,
        "word_proof": args.word_proof,
        "snapshot_depth": args.snapshot_depth if args.word_proof == "snapshot" else None,
        "points": records,
        "sign_change": sign_change,
    }
    jobs, expected = manifest(name, em_m, records, args.word_proof, args.snapshot_depth)
    for file, text in (
        ("jobs.tsv", jobs),
        ("expected.tsv", expected),
        ("certificates.json", json.dumps(payload, indent=1) + "\n"),
    ):
        temporary = out_dir / f"{file}.tmp"
        temporary.write_text(text, encoding="ascii")
        os.replace(temporary, out_dir / file)
    worst = max(abs(Fraction(r["rtl_check"]["value"])) for r in records)
    print(f"Certificates for all {len(starts)} start(s) of {path_plan.name} -> {out_dir}")
    for pair in sign_change:
        print(
            f"  sign change of Z on the line between t_raw {pair['t_a']} and {pair['t_b']}: "
            f"Z = {float(Fraction(pair['z_a'][0])):.4e} and {float(Fraction(pair['z_b'][0])):.4e} "
            f"(Arb); both windows keep the sign; {2 * len(pair['points'])} on-line jobs"
        )
    print(f"  every plan word inside its window; largest |RTL component| {float(worst):.3e}")
    print(
        f"  Arb {flint_version} at {args.precision} bits; words: "
        + (
            f"snapshot {args.snapshot_depth} cycles before the result"
            if args.word_proof == "snapshot"
            else "from reset"
        )
    )
    return 0


def check(args: argparse.Namespace) -> int:
    directory = args.dir.resolve()
    payload = json.loads((directory / "certificates.json").read_text(encoding="ascii"))
    required = (
        "schema_version",
        "path_plan",
        "path_plan_md5",
        "path_plan_settings",
        "em_m",
        "arb_precision_bits",
        "word_proof",
        "snapshot_depth",
        "points",
        "sign_change",
    )
    if not isinstance(payload, dict) or any(key not in payload for key in required):
        raise CertError(f"{directory / 'certificates.json'} is not one rh_cert_plan.py writes")
    if payload["schema_version"] != SCHEMA:
        raise CertError(
            f"certificates.json schema {payload['schema_version']}, expected {SCHEMA}: rebuild"
        )
    settings, fields, starts, words, plan_md5 = plan_inputs(REPO / payload["path_plan"])
    if plan_md5 != payload["path_plan_md5"] or settings != payload["path_plan_settings"]:
        raise CertError(
            f"{payload['path_plan']}/plan.tsv changed since the certificates were written"
        )
    if payload["em_m"] != int(fields["em_m"]):
        raise CertError("certificates.json M differs from the path plan")
    if payload["word_proof"] not in ("snapshot", "reset"):
        raise CertError("unknown word_proof in certificates.json")
    offline = [
        (int(r["sigma_raw"], 16), int(r["t_raw"], 16))
        for r in payload["points"]
        if r.get("kind") != "sign"
    ]
    if offline != starts:
        raise CertError("the certificates do not list exactly the plan's starts")
    arb = (
        certs.arb_precision(int(payload["arb_precision_bits"]))
        if args.reevaluate
        else contextlib.nullcontext()
    )
    with arb:
        for record in payload["points"]:
            point = int(record["sigma_raw"], 16), int(record["t_raw"], 16)
            if record.get("candidate") is None:
                raise CertError(f"missing certificate for 0x{point[0]:08x} 0x{point[1]:08x}")
            candidate = certs.Candidate.from_archive(record["candidate"])
            archived = tuple(
                certs.read_interval(record["analytic_projections_dyadic"][n])
                for n in certs.COMPONENTS
            )
            candidate.validate(archived[candidate.component])
            if args.reevaluate:
                fresh = certs.arb_projections(
                    certs.Rectangle(point[0], point[0], point[1], point[1])
                )
                candidate.validate(fresh[candidate.component])
            if (
                rtl_check(word_of(words, point), candidate) != record["rtl_check"]
                or not record["rtl_check"]["passes"]
            ):
                raise CertError(
                    f"{record['sigma_raw']} {record['t_raw']}: RTL pre-check differs or fails"
                )
            if payload["word_proof"] == "snapshot":
                snap = REPO / record["snapshot"]
                problem = snapshot_problem(
                    snap, point, words[point], int(payload["em_m"]), int(payload["snapshot_depth"])
                )
                if problem:
                    raise CertError(f"{snap} {problem}")
                if hashlib.md5(snap.read_bytes()).hexdigest() != record["snapshot_md5"]:
                    raise CertError(f"{snap} changed since certificates.json was written")
        signs = check_sign_change(payload, args.reevaluate)
    jobs, expected = manifest(
        Path(payload["path_plan"]).name,
        int(payload["em_m"]),
        payload["points"],
        payload["word_proof"],
        payload["snapshot_depth"] or 0,
    )
    for file, text in (("jobs.tsv", jobs), ("expected.tsv", expected)):
        if (directory / file).read_text(encoding="ascii") != text:
            raise CertError(f"{file} disagrees with certificates.json")
    print(
        f"{len(offline)} certificate(s) of {len(starts)} start(s) "
        f"and {signs} sign change(s) of Z checked against "
        + ("fresh" if args.reevaluate else "archived")
        + " Arb enclosures, the plan's RTL words"
        + (" and the snapshots" if payload["word_proof"] == "snapshot" else "")
        + ". No JasperGold result checked."
    )
    return 0


def check_sign_change(payload: Record, reevaluate: bool) -> int:
    """The sign-change records: windows on both components of each point, and their rotation."""
    sign_records = [r for r in payload["points"] if r.get("kind") == "sign"]
    for r in sign_records:
        if r["sigma_raw"] != f"0x{certs.SIGMA_HALF:08x}" or r["candidate"] is None:
            raise CertError(f"sign record {r['t_raw']} is not an on-line certificate")
    if not payload["sign_change"]:
        raise CertError("certificates.json lists no sign change of Z on the line")
    heights = set()
    for pair in payload["sign_change"]:
        t_a, t_b = int(pair["t_a"], 16), int(pair["t_b"], 16)
        if t_b != t_a + 1:
            raise CertError(f"sign pair {pair['t_a']} {pair['t_b']} is not two consecutive heights")
        z_a = [Fraction(v) for v in pair["z_a"]]
        z_b = [Fraction(v) for v in pair["z_b"]]
        if not ((z_a[1] < 0 < z_b[0]) or (z_b[1] < 0 < z_a[0])):
            raise CertError(
                f"sign pair {pair['t_a']} {pair['t_b']}: archived Z enclosures do not change sign"
            )
        if [int(point["t_raw"], 16) for point in pair["points"]] != [t_a, t_b]:
            raise CertError(
                f"sign pair {pair['t_a']} {pair['t_b']}: its points are not exactly t_a and t_b"
            )
        for point, z in ((pair["points"][0], z_a), (pair["points"][1], z_b)):
            records = [r for r in sign_records if r["t_raw"] == point["t_raw"]]
            if sorted(r["candidate"]["component"] for r in records) != sorted(certs.COMPONENTS):
                raise CertError(
                    f"sign point {point['t_raw']} needs exactly one window per component"
                )
            heights.add(point["t_raw"])
            box = [Fraction(v) for v in point["z_over_windows"]]
            if not ((box[1] < 0) if z[1] < 0 else (box[0] > 0)):
                raise CertError(
                    f"sign point {point['t_raw']}: the archived window box does not keep the sign"
                )
            if reevaluate:
                t_raw = int(point["t_raw"], 16)
                fresh = hardy_z(t_raw)
                if (fresh[1] < 0) != (z[1] < 0) or not (fresh[1] < 0 or fresh[0] > 0):
                    raise CertError(f"sign point {point['t_raw']}: fresh Z enclosure disagrees")
                windows = [
                    signed_window(certs.Candidate.from_archive(r["candidate"]))
                    for c in certs.COMPONENTS
                    for r in records
                    if r["candidate"]["component"] == c
                ]
                lo, hi = z_over_windows(t_raw, windows)
                if not ((hi < 0) if z[1] < 0 else (lo > 0)):
                    raise CertError(
                        f"sign point {point['t_raw']}: fresh window box does not keep the sign"
                    )
    if {r["t_raw"] for r in sign_records} != heights:
        raise CertError("the on-line certificates do not match the sign pairs' heights")
    return len(payload["sign_change"])


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)
    plan = sub.add_parser("plan", help="certify every start of a path plan and write the jobs")
    plan.add_argument("--path-plan", type=Path, default=paths.PLAN_ROOT / "t000e227d_r1_s1_m2")
    plan.add_argument("--word-proof", choices=("snapshot", "reset"), default="snapshot")
    plan.add_argument("--snapshot-depth", type=int, default=200, metavar="D")
    plan.add_argument("--parallel", type=int, default=2)
    plan.add_argument(
        "--precision", type=int, default=128, help="Arb precision in bits (default 128)"
    )
    plan.add_argument("--out-dir", type=Path)
    plan.add_argument(
        "--reuse-snapshots",
        action="store_true",
        help="reuse matching snapshot headers and pinned requests (not across an RTL change)",
    )
    chk = sub.add_parser("check", help="check a written certificate directory")
    chk.add_argument("--dir", type=Path, default=CERT_ROOT / "t000e227d_r1_s1_m2")
    chk.add_argument("--reevaluate", action="store_true", help="recompute every enclosure with Arb")
    args = parser.parse_args()
    if args.command == "plan" and (
        not 1 <= args.snapshot_depth <= 2000
        or not 1 <= args.parallel <= 8
        or not 64 <= args.precision <= 4096
    ):
        parser.error("--snapshot-depth 1..2000, --parallel 1..8, --precision 64..4096")
    try:
        return build(args) if args.command == "plan" else check(args)
    except (CertError, ValueError, paths.PlanError) as error:
        print(f"rh_cert_plan.py: {error}", file=sys.stderr)
        return 1
    except OSError as error:
        print(f"rh_cert_plan.py: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
