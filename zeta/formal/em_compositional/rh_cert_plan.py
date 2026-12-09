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
within E. Before writing a job, the plan's RTL word (from Verilator) is
checked against the window here, so a job is written only where the
simulated word already passes.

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
Arb, which needs python-flint; plan always does) and each snapshot's header
and md5. --reuse-snapshots keeps a snapshot already in place whose header
records the same word, depth, M, mode, state list and bern.mem, instead of
simulating it again (the RTL itself is not in the header: do not reuse
across an RTL change).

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

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
sys.path.insert(0, str(HERE))
import gen_offline_certs as certs  # noqa: E402
import rh_path_plan as paths  # noqa: E402

SCHEMA = 2
CERT_ROOT = HERE / "rh_certs"
STATE_CERT = HERE / "e2e" / "state_regs.txt"
LOW_BITS = (1 << (certs.WIDTH + certs.EXPW)) - 1
SIGN_BIT = certs.WIDTH + certs.EXPW
ZERO_BIT = SIGN_BIT + 1
SPECIAL_BIT = SIGN_BIT + 2
SNAP_PROPERTIES = (("ap_snapshot_matches_sim", "pass"), ("cp_snapshot_result", "covered"))


class CertError(Exception):
    pass


def rtl_check(word: tuple, candidate: certs.Candidate) -> dict:
    """The harness's certificate assertions on the plan's RTL word, in exact arithmetic."""
    z_re, z_im, ovf, unf = word
    component = (z_re, z_im)[candidate.component]
    finite = not (component >> SPECIAL_BIT & 1) and not (component >> ZERO_BIT & 1) \
        and component >> (certs.WIDTH - 1) & 1
    negative = bool(component >> SIGN_BIT & 1)
    value = certs.mpf_value(component & LOW_BITS) if finite else None
    lo, hi, error = map(certs.mpf_value, (candidate.rtl_lo, candidate.rtl_hi, candidate.error))
    passes = (finite and not ovf and not unf and negative == candidate.negative
              and lo <= value <= hi and value > error)
    return {
        "component_word": certs.word_literal(component),
        "flags_clear": not ovf and not unf,
        "passes": bool(passes),
        "value": None if value is None else float(-value if negative else value),
    }


def word_of(words: dict, point: tuple) -> tuple:
    if point not in words:
        raise CertError(f"0x{point[0]:08x} 0x{point[1]:08x} has no word in the plan")
    return words[point]


def snapshot_problem(snap: Path, word: tuple, em_m: int, depth: int) -> str:
    """Why a snapshot file is not the one this point needs, or "" when it is."""
    if not snap.is_file():
        return "missing"
    head = snap.read_text(encoding="ascii")[:4096]
    found = paths.SNAP_RESULT.search(head)
    if not found or (found[1], found[2]) != (paths.word_literal(word[0]), paths.word_literal(word[1])):
        return "records another word"
    state_md5 = hashlib.md5(STATE_CERT.read_bytes()).hexdigest()
    for line in (f"// ZETA_EM_M={em_m}\n", "// ZETA_SNAPSHOT_MODE=certificate\n",
                 f"// State list {STATE_CERT.name} (md5 {state_md5}).\n"):
        if line not in head:
            return f"lacks the header line {line.strip()!r}"
    if f"// the first result follows {depth} edges later" not in head:
        return f"is not {depth} cycles before the result"
    bern = REPO / "sim_build" / "zeta_formal" / "bern.mem"
    if bern.is_file() and f"(md5 {hashlib.md5(bern.read_bytes()).hexdigest()})" not in head:
        return "pins another bern.mem"
    return ""


def make_snapshot(point: tuple, word: tuple, candidate: certs.Candidate, em_m: int,
                  depth: int, out: Path) -> None:
    """Simulate the point alone in the certificate mode and pin its state depth cycles back."""
    sigma, t = point
    with tempfile.TemporaryDirectory(prefix="zeta_cert_snap_") as work:
        vcd = Path(work) / "point.vcd"
        if any(c.isspace() or c == '"' for c in str(vcd)):
            raise CertError(f"the temporary directory {work} has a space; set TMPDIR to a path without one")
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
            "ZETA_SIM_VCD": str(vcd),
            "ZETA_SIM_BUILD": str(Path(work) / "build"),
        }
        run = subprocess.run(
            ["bash", str(HERE / "sim" / "run_point.sh"), f"{sigma:08x}", f"{t:08x}"],
            cwd=REPO, env=env, capture_output=True, text=True, check=False,
        )
        # Status 3: an assertion fired. Only the RH property may, at a
        # counterexample; a certificate assertion must hold here, since the
        # word passed the pre-check.
        fired = [line for line in run.stdout.splitlines() if "%Error" in line and "Assertion failed" in line]
        if run.returncode not in (0, 3) or any("ap_small_implies_near_half" not in line for line in fired):
            raise CertError(f"run_point.sh for 0x{sigma:08x} 0x{t:08x} stopped with status "
                            f"{run.returncode}:\n{(run.stderr or run.stdout)[-2000:]}")
        results = [m for m in map(paths.RESULT.match, run.stdout.splitlines()) if m]
        if len(results) != 1:
            raise CertError(f"the certificate run of 0x{sigma:08x} 0x{t:08x} printed {len(results)} results")
        m = results[0]
        alone = (int(m[1], 16), int(m[2], 16), int(m[4]), int(m[5]))
        if alone != word:
            raise CertError(f"0x{sigma:08x} 0x{t:08x} alone gives another word than in the plan")
        snap = subprocess.run(
            [sys.executable, str(HERE / "sim" / "trace_snapshot.py"), str(vcd),
             "--before-result", str(depth), "--state", str(STATE_CERT), "--out", str(out)],
            cwd=REPO, capture_output=True, text=True, check=False,
        )
        if snap.returncode != 0:
            raise CertError(f"trace_snapshot.py for 0x{sigma:08x} 0x{t:08x} failed:\n"
                            f"{(snap.stderr or snap.stdout)[-2000:]}")
    problem = snapshot_problem(out, word, em_m, depth)
    if problem:
        raise CertError(f"{out} {problem}")


def manifest(name: str, em_m: int, records: list, word_proof: str, depth: int) -> tuple[str, str]:
    jobs, expected = [], []
    for record in records:
        if record["candidate"] is None:
            continue
        sigma, t = int(record["sigma_raw"], 16), int(record["t_raw"], 16)
        candidate = certs.Candidate.from_archive(record["candidate"])
        job = f"cert_{name}_p{sigma:08x}_{t:08x}" + (f"_d{depth}" if word_proof == "snapshot" else "")
        options = {
            "ZETA_KIND": "e2e",
            "ZETA_JOB": job,
            "ZETA_CERTIFY_OFFLINE": "1",
            "ZETA_SIGMA_LO": f"32'h{sigma:08x}", "ZETA_SIGMA_HI": f"32'h{sigma:08x}",
            "ZETA_T_LO": f"32'h{t:08x}", "ZETA_T_HI": f"32'h{t:08x}",
            "ZETA_CERT_COMPONENT": str(candidate.component),
            "ZETA_CERT_NEGATIVE": str(int(candidate.negative)),
            "ZETA_CERT_RTL_LO": certs.word_literal(candidate.rtl_lo),
            "ZETA_CERT_RTL_HI": certs.word_literal(candidate.rtl_hi),
            "ZETA_CERT_ERROR": certs.word_literal(candidate.error),
            "ZETA_EM_M": str(em_m),
            "ZETA_ASSUME_MUL": "0",
        }
        expect = [(p, "pass") for p in certs.PASS_PROPERTIES] + [(p, "covered") for p in certs.COVER_PROPERTIES]
        if word_proof == "snapshot":
            # A snapshot needs the free registers JasperGold leaves after its
            # reset (README, "Starting from a simulated state").
            options["ZETA_RESET_ZERO"] = "0"
            options["ZETA_SNAPSHOT"] = record["snapshot"]
            expect += list(SNAP_PROPERTIES)
        jobs.append("\t".join(f"{k}={v}" for k, v in options.items()) + "\n")
        expected.extend(f"{job}\t{p}\t{o}\n" for p, o in expect)
    return "".join(jobs), "".join(expected)


def plan_inputs(path_plan: Path) -> tuple[str, dict, list, dict, str]:
    plan_file = path_plan / "plan.tsv"
    if not plan_file.is_file():
        raise FileNotFoundError(f"no plan.tsv in {path_plan}")
    settings, starts, words = paths.read_plan(plan_file)
    fields = dict(item.split("=", 1) for item in settings.split())
    return settings, fields, starts, words, hashlib.md5(plan_file.read_bytes()).hexdigest()


def build(args: argparse.Namespace) -> int:
    path_plan = args.path_plan.resolve()
    try:
        plan_rel = path_plan.relative_to(REPO)
    except ValueError:
        raise CertError(f"--path-plan must be inside {REPO}: certificates.json records it relative to zeta/")
    settings, fields, starts, words, plan_md5 = plan_inputs(path_plan)
    em_m = int(fields["em_m"])
    name = path_plan.name
    out_dir = (args.out_dir or CERT_ROOT / name).resolve()
    try:
        out_dir.relative_to(REPO)
    except ValueError:
        raise CertError(f"--out-dir must be inside {REPO}: the farm reads the snapshots by their path from zeta/")
    out_dir.mkdir(parents=True, exist_ok=True)
    records = []
    with certs.arb_precision(args.precision) as flint_version:
        for point in starts:
            rectangle = certs.Rectangle(point[0], point[0], point[1], point[1])
            projections = certs.arb_projections(rectangle)
            candidate = certs.choose_candidate(projections)
            record = {
                "sigma_raw": f"0x{point[0]:08x}", "t_raw": f"0x{point[1]:08x}",
                "analytic_projections_dyadic": {
                    n: certs.interval_archive(i) for n, i in zip(certs.COMPONENTS, projections)},
                "candidate": None if candidate is None else candidate.archived(),
                "rtl_check": None, "snapshot": None, "snapshot_md5": None,
            }
            if candidate is not None:
                record["rtl_check"] = rtl_check(word_of(words, point), candidate)
            records.append(record)
    unresolved = [r for r in records if r["candidate"] is None]
    failing = [r for r in records if r["rtl_check"] is not None and not r["rtl_check"]["passes"]]
    if failing:
        listed = ", ".join(f"{r['sigma_raw']} {r['t_raw']}" for r in failing[:5])
        raise CertError(f"{len(failing)} plan word(s) outside their certificate window, first {listed}: "
                        "the simulated RTL already fails there; nothing written")

    # The three index files go together, after the slow part.
    for old in ("certificates.json", "jobs.tsv", "expected.tsv"):
        (out_dir / old).unlink(missing_ok=True)
    snap_dir = out_dir / "snapshots"
    if args.word_proof == "snapshot":
        from concurrent.futures import ThreadPoolExecutor, as_completed
        snap_dir.mkdir(exist_ok=True)
        todo = [r for r in records if r["candidate"] is not None]
        for r in todo:
            r["snapshot"] = str((snap_dir / f"p{r['sigma_raw'][2:]}_{r['t_raw'][2:]}_d{args.snapshot_depth}.sv")
                                .relative_to(REPO))
        def point_of(r: dict) -> tuple:
            return int(r["sigma_raw"], 16), int(r["t_raw"], 16)
        build_list = [r for r in todo if not (args.reuse_snapshots and not snapshot_problem(
            REPO / r["snapshot"], word_of(words, point_of(r)), em_m, args.snapshot_depth))]
        print(f"{len(todo)} certificate snapshot(s), {args.snapshot_depth} cycles before each result; "
              f"{len(todo) - len(build_list)} reused, {len(build_list)} to simulate:", flush=True)
        done = 0
        with ThreadPoolExecutor(max_workers=args.parallel) as pool:
            futures = {
                pool.submit(make_snapshot, point_of(r), word_of(words, point_of(r)),
                            certs.Candidate.from_archive(r["candidate"]), em_m, args.snapshot_depth,
                            REPO / r["snapshot"]): r for r in build_list}
            try:
                for future in as_completed(futures):
                    future.result()
                    done += 1
                    print(f"  snapshot {done}/{len(build_list)}: {Path(futures[future]['snapshot']).name}", flush=True)
            except BaseException:
                pool.shutdown(wait=True, cancel_futures=True)
                raise
        for r in todo:
            r["snapshot_md5"] = hashlib.md5((REPO / r["snapshot"]).read_bytes()).hexdigest()
        keep = {REPO / r["snapshot"] for r in todo}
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
    }
    jobs, expected = manifest(name, em_m, records, args.word_proof, args.snapshot_depth)
    for file, text in (("jobs.tsv", jobs), ("expected.tsv", expected),
                       ("certificates.json", json.dumps(payload, indent=1) + "\n")):
        temporary = out_dir / f"{file}.tmp"
        temporary.write_text(text, encoding="ascii")
        os.replace(temporary, out_dir / file)
    worst = max((abs(Fraction(r["rtl_check"]["value"])) for r in records if r["rtl_check"]), default=0)
    print(f"{len(records)} start(s) of {path_plan.name}: {len(records) - len(unresolved)} certificate(s), "
          f"{len(unresolved)} without one -> {out_dir}")
    print(f"  every plan word inside its window; largest |RTL component| {float(worst):.3e}")
    print(f"  Arb {flint_version} at {args.precision} bits; words: "
          + (f"snapshot {args.snapshot_depth} cycles before the result" if args.word_proof == "snapshot"
             else "from reset"))
    if unresolved:
        print("  WITHOUT a certificate: " + ", ".join(f"{r['sigma_raw']} {r['t_raw']}" for r in unresolved))
    return 0


def check(args: argparse.Namespace) -> int:
    directory = args.dir.resolve()
    payload = json.loads((directory / "certificates.json").read_text(encoding="ascii"))
    required = ("schema_version", "path_plan", "path_plan_md5", "path_plan_settings", "em_m",
                "arb_precision_bits", "word_proof", "snapshot_depth", "points")
    if not isinstance(payload, dict) or any(key not in payload for key in required):
        raise CertError(f"{directory / 'certificates.json'} is not one rh_cert_plan.py writes")
    if payload["schema_version"] != SCHEMA:
        raise CertError(f"certificates.json schema {payload['schema_version']}, expected {SCHEMA}: write it again")
    settings, _fields, starts, words, plan_md5 = plan_inputs(REPO / payload["path_plan"])
    if plan_md5 != payload["path_plan_md5"] or settings != payload["path_plan_settings"]:
        raise CertError(f"{payload['path_plan']}/plan.tsv changed since the certificates were written")
    points = [(int(r["sigma_raw"], 16), int(r["t_raw"], 16)) for r in payload["points"]]
    if points != starts:
        raise CertError("the certificates do not list exactly the plan's starts")
    arb = certs.arb_precision(int(payload["arb_precision_bits"])) if args.reevaluate else contextlib.nullcontext()
    with arb:
        for record, point in zip(payload["points"], points):
            if record["candidate"] is None:
                continue
            candidate = certs.Candidate.from_archive(record["candidate"])
            archived = tuple(certs.read_interval(record["analytic_projections_dyadic"][n]) for n in certs.COMPONENTS)
            candidate.validate(archived[candidate.component])
            if args.reevaluate:
                fresh = certs.arb_projections(certs.Rectangle(point[0], point[0], point[1], point[1]))
                candidate.validate(fresh[candidate.component])
            if rtl_check(word_of(words, point), candidate) != record["rtl_check"] or not record["rtl_check"]["passes"]:
                raise CertError(f"{record['sigma_raw']} {record['t_raw']}: RTL pre-check differs or fails")
            if payload["word_proof"] == "snapshot":
                snap = REPO / record["snapshot"]
                problem = snapshot_problem(snap, words[point], int(payload["em_m"]), int(payload["snapshot_depth"]))
                if problem:
                    raise CertError(f"{snap} {problem}")
                if hashlib.md5(snap.read_bytes()).hexdigest() != record["snapshot_md5"]:
                    raise CertError(f"{snap} changed since certificates.json was written")
    jobs, expected = manifest(Path(payload["path_plan"]).name, int(payload["em_m"]), payload["points"],
                              payload["word_proof"], payload["snapshot_depth"] or 0)
    for file, text in (("jobs.tsv", jobs), ("expected.tsv", expected)):
        if (directory / file).read_text(encoding="ascii") != text:
            raise CertError(f"{file} disagrees with certificates.json")
    count = sum(r["candidate"] is not None for r in payload["points"])
    print(f"{count} certificate(s) of {len(points)} start(s) checked against "
          + ("fresh" if args.reevaluate else "archived") + " Arb enclosures, the plan's RTL words"
          + (" and the snapshots" if payload["word_proof"] == "snapshot" else "") + ". No JasperGold result checked.")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)
    plan = sub.add_parser("plan", help="certify every start of a path plan and write the jobs")
    plan.add_argument("--path-plan", type=Path, default=paths.PLAN_ROOT / "t000e227d_r1_s1_m2")
    plan.add_argument("--word-proof", choices=("snapshot", "reset"), default="snapshot")
    plan.add_argument("--snapshot-depth", type=int, default=200, metavar="D")
    plan.add_argument("--parallel", type=int, default=2)
    plan.add_argument("--precision", type=int, default=128, help="Arb precision in bits (default 128)")
    plan.add_argument("--out-dir", type=Path)
    plan.add_argument("--reuse-snapshots", action="store_true",
                      help="keep a snapshot in place whose header matches (not across an RTL change)")
    chk = sub.add_parser("check", help="check a written certificate directory")
    chk.add_argument("--dir", type=Path, default=CERT_ROOT / "t000e227d_r1_s1_m2")
    chk.add_argument("--reevaluate", action="store_true", help="recompute every enclosure with Arb")
    args = parser.parse_args()
    if args.command == "plan" and (not 1 <= args.snapshot_depth <= 2000 or not 1 <= args.parallel <= 8
                                   or not 64 <= args.precision <= 4096):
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
    if sys.version_info < (3, 9):
        sys.exit("rh_cert_plan.py needs Python 3.9 or newer")
    sys.exit(main())
