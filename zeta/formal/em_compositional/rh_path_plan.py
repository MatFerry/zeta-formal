"""The split RH path proof: from the counterexample list to the path plan.

    python3 formal/em_compositional/rh_path_plan.py plan
        (--sweep | --cex-list FILE --final FILE [--allow-incomplete])
        [--word-proof snapshot|reset] [--snapshot-depth 200] [--parallel 2]
        [--t-cand 0xe227d] [--radius-exp 1] [--path-steps 1] [--em-m 2]
        [--out-dir DIR] [--sim-output FILE]
    python3 formal/em_compositional/rh_path_plan.py oracle --plan FILE
        --out FILE --settings LINE

run_rh_path.tcl walks a Newton path from a start that is free in a box
around one candidate zero. Proved in one piece that is three transactions of
2,668 cycles from reset with symbolic inputs, which did not close. The split:

  1. stage = cex in run_rh_path.tcl: the counterexample loop of run.tcl on
     ap_small_implies_near_half over the same box (a window run, no path)
     lists every off-line point with a small result, <job>.cex.tsv. Its last
     status (<job>.final.tsv) must prove no further point fails, bind the
     list digest, and prove request progress on the unexcluded window.
  2. plan (this script, where Verilator runs): one Verilator build of the
     path harness over the box (run_point.sh, ZETA_PATH_BOX) walks the path
     from every listed start and records each request and its RTL word. It
     writes <out-dir>/plan.tsv (settings, starts, words) and the manifest of
     the farm jobs, jobs.tsv and expected.tsv:
       - one point job per distinct request (stage 2): from reset at that
         point, ap_matches_golden proves the RTL gives exactly the listed
         word (ZETA_EXPECT_RE/IM with ZETA_EXPECT_EM_M);
       - one walk job (stage 3): the path harness with the datapath replaced
         by zeta_path_oracle (ZETA_PATH_PLAN), which answers every request
         with the listed word, asserts every request is listed
         (ap_oracle_hit), and assumes the start is a listed one. The path
         assertions then look a few hundred cycles deep.
     Expected outcomes come from the same Verilator runs.
  3. stage = plan in run_rh_path.tcl runs the manifest with run_suite.tcl and
     summarize.py compares.

Together: every off-line point of the box with a small RTL result is listed
(stage 1, as far as its last status says), the walk from each one uses only
words the RTL is proved to give (stage 2), and every such walk ends on the
line at t_cand (stage 3). What it does not show: anything outside the box,
or that the RTL word is close to zeta (that is the certificate runs).

Two weaker variants, recorded in plan.tsv, for when the proofs above do not
close (stage cex found nothing in 17.7 h, and one point from reset was still
open after 23 h):
  --sweep takes the list from Verilator instead of stage 1: every point of
      the box is walked, and the starts are those whose own word is small and
      off the line. The list is then complete as far as the simulation is.
  --word-proof snapshot (the default) makes each point job start from a
      simulated state D cycles before its result (--snapshot-depth, 200)
      instead of from reset: run_point.sh simulates the point alone with a
      VCD, sim/trace_snapshot.py pins the point-mode registers
      (e2e/state_regs_point.txt) from it, and the job proves the last D
      cycles (ap_snapshot_matches_sim and ap_matches_golden). Both the
      simulation and the job ask once (ZETA_ONE_REQUEST, which run.tcl sets
      for a point-mode snapshot), so the proof ends with that result. The
      first cycles of each word are simulation, not proof. The snapshots go to
      <out-dir>/snapshots/. --word-proof reset gives the from-reset jobs.
  Each point is simulated alone for its snapshot, and its word must equal the
  one the walks got: a word that depended on the requests before it would
  stop the plan.

oracle (run.tcl calls it for ZETA_PATH_PLAN) writes the zeta_path_oracle
module of a plan, after checking that the plan's settings line equals the
run's (LINE, built by run.tcl).

--sim-output parses a saved run_point.sh output instead of running Verilator.
Exit status: 0 done, 1 an inconsistency (named), 2 usage or missing input.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import TypedDict

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
sys.path.insert(0, str(HERE))
import gen_jobs  # noqa: E402  (E2E_ASSERTS: the expectations every e2e job shares)
import rom_bind  # noqa: E402

SIGMA_HALF = 0x8000
WIDTH = 64
MPW = 87
PLAN_ROOT = HERE / "rh_path"
EPS1_EXP = -16
STATE_POINT = HERE / "e2e" / "state_regs_point.txt"
# Settings of the caller that may reach run_point.sh; every other ZETA_*
# variable is dropped, so a value left in the shell cannot change the build.
SIM_KEEP = ("ZETA_PYTHON", "ZETA_SIM_BUILD", "ZETA_SIM_JOBS")


Point = tuple[int, int]
Settings = dict[str, int]
SimWord = tuple[int, int, int, int, int]  # real, imaginary, below_eps, ovf, unf
PlanWord = tuple[int, int, int, int]  # real, imaginary, ovf, unf


class Walk(TypedDict):
    requests: list[Point]
    end: dict[str, int]
    fired: list[str]


class PlanError(Exception):
    pass


def box_settings(t_cand: int, radius_exp: int, path_steps: int, em_m: int) -> Settings:
    """The box and thresholds of run_rh_path.tcl (keep the two in step)."""
    if not 0 <= t_cand <= 0x7FFFFFFF:
        raise PlanError("t_cand must be a legal t_raw")
    if not 1 <= path_steps <= 16 or not 1 <= em_m <= 50 or radius_exp < 0:
        raise PlanError("path_steps 1..16, em_m 1..50 and radius_exp >= 0 are needed")
    t_int = t_cand >> 16
    slope_bits = 1 if t_int < 256 else 2 if t_int < 4096 else 3
    eps_exp = -16 + radius_exp + slope_bits
    half_box = 1 << (radius_exp + slope_bits + 1)
    if eps_exp > -10:
        raise PlanError(
            f"radius_exp {radius_exp} gives eps_exp {eps_exp}; the path needs -10 or less"
        )
    return {
        "t_cand": t_cand,
        "radius_exp": radius_exp,
        "path_steps": path_steps,
        "em_m": em_m,
        "eps_exp": eps_exp,
        "eps1_exp": EPS1_EXP,
        "sigma_lo": SIGMA_HALF - half_box,
        "sigma_hi": SIGMA_HALF + half_box,
        "t_lo": max(0, t_cand - half_box),
        "t_hi": min(0x7FFFFFFF, t_cand + half_box),
    }


def settings_line(s: Settings, rom: str) -> str:
    """The settings line of a plan; run.tcl builds the same one for a walk."""
    return (
        f"eps_exp={s['eps_exp']} eps1_exp={s['eps1_exp']} em_m={s['em_m']} "
        f"path_steps={s['path_steps']} t_cand=0x{s['t_cand']:08x} "
        f"sigma=0x{s['sigma_lo']:08x}..0x{s['sigma_hi']:08x} "
        f"t=0x{s['t_lo']:08x}..0x{s['t_hi']:08x} rom={rom}"
    )


def tolerance(eps1_exp: int) -> int:
    """SIGMA_EPS_RAW of the harness: raw steps from 1/2 that count as on the line."""
    return 1 if eps1_exp <= -16 else 1 << 32 if eps1_exp >= 16 else 1 << (eps1_exp + 16)


def normalized(word: int) -> bool:
    return bool(word >> (MPW - 1) & 1 or word >> (MPW - 2) & 1 or word >> (WIDTH - 1) & 1)


def word_literal(value: int) -> str:
    return f"87'h{value:022x}"


def rom_md5() -> str:
    path = rom_bind.OUT
    if rom_bind.check(path) != 0:
        raise PlanError(f"{path} does not match the .mem files (see above)")
    return hashlib.md5(path.read_bytes()).hexdigest()


def read_cex_list(path: Path, s: Settings, rom: str) -> tuple[list[Point], dict[str, str], str]:
    """The points of run.tcl's counterexample list and its settings, after checking them."""
    want = {
        "eps_exp": str(s["eps_exp"]),
        "eps1_exp": str(s["eps1_exp"]),
        "symmetry": "0",
        "em_m": str(s["em_m"]),
        "radius": "0",
        "sigma": f"0x{s['sigma_lo']:08x}..0x{s['sigma_hi']:08x}",
        "t": f"0x{s['t_lo']:08x}..0x{s['t_hi']:08x}",
        "rom": rom,
        "assume_mul": "0",
        "reset_zero": "0",
    }
    found = None
    points: list[Point] = []
    contents = path.read_bytes()
    for number, raw in enumerate(contents.decode("ascii").splitlines(), 1):
        line = raw.strip()
        if line.startswith("# settings:"):
            fields = dict(word.split("=", 1) for word in line[len("# settings:") :].split())
            if found is not None and fields != found:
                raise PlanError(f"{path}:{number}: a second, different settings line")
            found = fields
            continue
        if not line or line.startswith("#"):
            continue
        match = re.fullmatch(r"0x([0-9a-fA-F]{1,8})\s+0x([0-9a-fA-F]{1,8})", line)
        if not match:
            raise PlanError(f"{path}:{number}: expected 0x<sigma_raw> 0x<t_raw>, got {line!r}")
        point = (int(match[1], 16), int(match[2], 16))
        if point not in points:
            points.append(point)
    if found is None:
        raise PlanError(f"{path}: no settings line; is it a list written by run.tcl's loop?")
    wrong: dict[str, tuple[str | None, str | None]] = {
        key: (found.get(key), value) for key, value in want.items() if found.get(key) != value
    }
    # Keys the plan does not know (xi_column=1 and claim_eps_exp under the xi
    # column assumption) mean a proof that left part of the box unchecked.
    wrong.update({key: (have, None) for key, have in found.items() if key not in want})
    if wrong:
        detail = ", ".join(
            f"{key}: list {have!r}, plan {need!r}" for key, (have, need) in wrong.items()
        )
        raise PlanError(f"{path} was made with other settings ({detail})")
    if not points:
        raise PlanError(f"{path} lists no counterexample: there is no path to walk")
    for sigma, t in points:
        if not (s["sigma_lo"] <= sigma <= s["sigma_hi"] and s["t_lo"] <= t <= s["t_hi"]):
            raise PlanError(f"{path}: 0x{sigma:08x} 0x{t:08x} is outside the box")
    return points, found, hashlib.md5(contents).hexdigest()


def read_final(
    path: Path, list_settings: dict[str, str], count: int, allow_incomplete: bool, list_md5: str
) -> tuple[str, bool]:
    """The loop's last status (<job>.final.tsv) for this list: (header text, complete).

    It must be the status of ap_small_implies_near_half from a run with the
    list's settings that excluded exactly the listed points. Unless it is
    proven the list may miss starts, and the plan is refused without
    --allow-incomplete."""
    lines = [line for line in path.read_text(encoding="ascii").splitlines() if line.strip()]
    if len(lines) != 1:
        raise PlanError(f"{path}: expected the one line run.tcl writes")
    fields = lines[0].split("\t")
    if len(fields) < 9:
        raise PlanError(f"{path}: expected job, property, status, ... as run.tcl writes")
    if fields[1].split(".")[-1] != "ap_small_implies_near_half":
        raise PlanError(f"{path}: the status of {fields[1]!r}, not of ap_small_implies_near_half")
    if not fields[7].startswith("settings:"):
        raise PlanError(f"{path}: no settings field")
    final_settings = dict(word.split("=", 1) for word in fields[7][len("settings:") :].split())
    if final_settings != list_settings:
        raise PlanError(f"{path} was written by a run with other settings than the list")
    if fields[5] != f"exclusions={count}":
        raise PlanError(
            f"{path}: {fields[5]}, but the list has {count} point(s): stale, or of another list"
        )
    # A target that never receives a result can pass vacuously. Require
    # protocol proofs from the original window, before the first exclusion.
    required = [*gen_jobs.REQUEST_ASSERTS, "ap_result_has_request"]
    missing = []
    if fields[2].strip().lower() != "proven" or not fields[8].startswith("proven:"):
        missing.append("successful final proof")
    if len(fields) == 9:
        missing.extend(["request progress", "list digest"])
    elif len(fields) == 11:
        progress = fields[9].split()
        if sorted(progress) != sorted(f"{name}=proven" for name in required):
            missing.append(f"request progress ({fields[9]})")
        if fields[10] == "list_md5=unavailable":
            missing.append("list digest")
        elif fields[10] != f"list_md5={list_md5}":
            raise PlanError(f"{path}: list digest mismatch, stale or replaced counterexample list")
    else:
        raise PlanError(f"{path}: malformed final report")
    complete = not missing
    text = f"{fields[2]} ({fields[5]}; {fields[8]})"
    if missing:
        text += f"; missing {', '.join(missing)}"
        if not allow_incomplete:
            raise PlanError(f"{path}: {text}. Continue stage cex, or pass --allow-incomplete.")
    return (text if complete else f"INCOMPLETE: {text}"), complete


def sim_env() -> dict[str, str]:
    return {
        key: value
        for key, value in os.environ.items()
        if not key.startswith("ZETA_") or key in SIM_KEEP
    }


def box_points(s: Settings) -> list[Point]:
    return [
        (sigma, t)
        for sigma in range(s["sigma_lo"], s["sigma_hi"] + 1)
        for t in range(s["t_lo"], s["t_hi"] + 1)
    ]


def run_sim(s: Settings, starts: list[Point]) -> str:
    """Run every start on one Verilator build of the path harness over the box."""
    with tempfile.NamedTemporaryFile("w", suffix=".starts", delete=False) as handle:
        handle.write("".join(f"{sigma:08x} {t:08x}\n" for sigma, t in starts))
        starts_file = handle.name
    env = {
        **sim_env(),
        "ZETA_RH_PATH": "1",
        "ZETA_PATH_STEPS": str(s["path_steps"]),
        "ZETA_PATH_CANDIDATE_T": f"{s['t_cand']:08x}",
        "ZETA_EM_M": str(s["em_m"]),
        "ZETA_EPS_EXP": str(s["eps_exp"]),
        "ZETA_EPS_FROM_RE_ONEHALF_EXP": str(s["eps1_exp"]),
        "ZETA_PATH_BOX": f"{s['sigma_hi']:08x} {s['t_hi']:08x}",
        "ZETA_SIM_STARTS": starts_file,
        "ZETA_ROM_BIND": "1",
    }
    try:
        result = subprocess.run(
            [
                "bash",
                str(HERE / "sim" / "run_point.sh"),
                f"{s['sigma_lo']:08x}",
                f"{s['t_lo']:08x}",
            ],
            cwd=REPO,
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
    finally:
        os.unlink(starts_file)
    if result.returncode not in (0, 3):
        raise PlanError(
            f"run_point.sh stopped with status {result.returncode}:\n{result.stderr[-2000:]}"
        )
    return result.stdout


PATH_REQUEST = re.compile(
    r"^PATH request sigma_raw=([0-9a-f]+) t_raw=([0-9a-f]+) probe=([01]) move=(\d+)$"
)
RESULT = re.compile(
    r"^RESULT \d+ .*?z_re=([0-9a-f]+) z_im=([0-9a-f]+) below_eps=([01]) .*?ovf=([01]) unf=([01])\b"
)
PATH_END = re.compile(
    r"^PATH end done=([01]) converged=([01]) lost=([01]) moves=(\d+) "
    r"candidate sigma_raw=([0-9a-f]+) t_raw=([0-9a-f]+)$"
)


def parse_sim(output: str, starts: list[Point]) -> tuple[dict[Point, Walk], dict[Point, SimWord]]:
    """Requests and ends per start, and the word of every requested point."""
    walks: dict[Point, Walk] = {}
    words: dict[Point, SimWord] = {}
    current = None
    pending_request = None
    for raw in output.splitlines():
        line = raw.strip()
        if m := re.fullmatch(r"START ([0-9a-f]{8}) ([0-9a-f]{8})", line):
            current = (int(m[1], 16), int(m[2], 16))
            if current in walks:
                raise PlanError(f"start 0x{current[0]:08x} 0x{current[1]:08x} was run twice")
            walks[current] = {"requests": [], "end": {}, "fired": []}
            pending_request = None
        elif current is None:
            continue
        elif m := PATH_REQUEST.match(line):
            pending_request = (int(m[1], 16), int(m[2], 16))
        elif m := RESULT.match(line):
            if pending_request is None:
                raise PlanError(f"a result without its PATH request line: {line}")
            word = (int(m[1], 16), int(m[2], 16), int(m[3]), int(m[4]), int(m[5]))
            if words.setdefault(pending_request, word) != word:
                raise PlanError(
                    f"0x{pending_request[0]:08x} 0x{pending_request[1]:08x} "
                    "gave two different words"
                )
            walks[current]["requests"].append(pending_request)
            pending_request = None
        elif m := PATH_END.match(line):
            walks[current]["end"] = {
                "done": int(m[1]),
                "converged": int(m[2]),
                "lost": int(m[3]),
                "moves": int(m[4]),
                "sigma": int(m[5], 16),
                "t": int(m[6], 16),
            }
        elif "%Error" in line:
            walks[current]["fired"].append(line)
    missing = [
        p for p in starts if p not in walks or not walks[p]["end"] or not walks[p]["requests"]
    ]
    if missing:
        raise PlanError(
            f"no complete walk in the output for {len(missing)} start(s), "
            f"first 0x{missing[0][0]:08x} 0x{missing[0][1]:08x}"
        )
    for start in starts:
        if walks[start]["requests"][0] != start:
            raise PlanError(
                f"the walk from 0x{start[0]:08x} 0x{start[1]:08x} did not request it first"
            )
    return walks, words


SNAP_RESULT = re.compile(
    r"^// \d+ state signals pinned\. Simulated result z_re=(87'h[0-9a-f]+) z_im=(87'h[0-9a-f]+)\.$",
    re.M,
)


def make_snapshot(s: Settings, point: Point, word: SimWord, depth: int, out: Path) -> str:
    """Simulate one point alone with a VCD and write its snapshot D cycles before the result.

    Returns a short note; raises PlanError when the point's word differs from
    the walks' or the snapshot does not hold it."""
    sigma, t = point
    with tempfile.TemporaryDirectory(prefix="zeta_plan_snap_") as work:
        vcd = Path(work) / "point.vcd"
        if any(c.isspace() or c == '"' for c in str(vcd)):
            raise PlanError(
                f"the temporary directory {work} has a space; set TMPDIR to a path without one"
            )
        env = {
            **sim_env(),
            "ZETA_EM_M": str(s["em_m"]),
            "ZETA_EPS_EXP": str(s["eps_exp"]),
            "ZETA_EPS_FROM_RE_ONEHALF_EXP": str(s["eps1_exp"]),
            "ZETA_ROM_BIND": "1",
            "ZETA_ONE_REQUEST": "1",
            "ZETA_SIM_VCD": str(vcd),
            # A build per point (the point is a constant); deleted with the VCD.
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
        # 3: an assertion fired, as ap_small_implies_near_half does at a counterexample.
        if run.returncode not in (0, 3):
            raise PlanError(
                f"run_point.sh for 0x{sigma:08x} 0x{t:08x} stopped with status "
                f"{run.returncode}:\n{run.stderr[-2000:]}"
            )
        results = [m for m in map(RESULT.match, run.stdout.splitlines()) if m]
        if len(results) != 1:
            raise PlanError(
                f"the one-request run of 0x{sigma:08x} 0x{t:08x} printed {len(results)} results"
            )
        first = results[0]
        alone = (int(first[1], 16), int(first[2], 16), int(first[3]), int(first[4]), int(first[5]))
        if alone != word:
            raise PlanError(
                f"0x{sigma:08x} 0x{t:08x} alone gives another word than on the walks: "
                "the result depends on the requests before it"
            )
        snap = subprocess.run(
            [
                sys.executable,
                str(HERE / "sim" / "trace_snapshot.py"),
                str(vcd),
                "--before-result",
                str(depth),
                "--state",
                str(STATE_POINT),
                "--out",
                str(out),
            ],
            cwd=REPO,
            capture_output=True,
            text=True,
            check=False,
        )
        if snap.returncode != 0:
            raise PlanError(
                f"trace_snapshot.py for 0x{sigma:08x} 0x{t:08x} failed:\n"
                f"{(snap.stderr or snap.stdout)[-2000:]}"
            )
    head = out.read_text(encoding="ascii")[:4096]
    m = SNAP_RESULT.search(head)
    if not m or (m[1], m[2]) != (word_literal(word[0]), word_literal(word[1])):
        raise PlanError(f"{out} does not record the word of 0x{sigma:08x} 0x{t:08x}")
    if f"// ZETA_EM_M={s['em_m']}\n" not in head or "// ZETA_SNAPSHOT_MODE=point\n" not in head:
        raise PlanError(f"{out} is not a point-mode snapshot at M = {s['em_m']}")
    return snap.stdout.strip()


def make_snapshots(
    s: Settings,
    words: dict[Point, SimWord],
    points: list[Point],
    depth: int,
    snap_dir: Path,
    parallel: int,
) -> dict[Point, Path]:
    """One snapshot per point, a few at a time; returns point -> file."""
    from concurrent.futures import ThreadPoolExecutor, as_completed

    snap_dir.mkdir(parents=True, exist_ok=True)
    files = {point: snap_dir / f"p{point[0]:08x}_{point[1]:08x}_d{depth}.sv" for point in points}
    done = 0
    with ThreadPoolExecutor(max_workers=max(1, parallel)) as pool:
        futures = {
            pool.submit(make_snapshot, s, point, words[point], depth, files[point]): point
            for point in points
        }
        try:
            for future in as_completed(futures):
                future.result()
                done += 1
                print(f"  snapshot {done}/{len(points)}: {files[futures[future]].name}", flush=True)
        except BaseException:
            # Do not start the builds still queued (one Verilator build each).
            pool.shutdown(wait=True, cancel_futures=True)
            raise
    # Snapshots of an earlier plan that this one does not use would be committed by mistake.
    for stale in snap_dir.glob("p*_*_d*.sv"):
        if stale not in files.values():
            stale.unlink()
    return files


def build_plan(args: argparse.Namespace) -> int:
    s = box_settings(args.t_cand, args.radius_exp, args.path_steps, args.em_m)
    rom = rom_md5()
    settings = settings_line(s, rom)
    tol = tolerance(s["eps1_exp"])
    if args.sweep:
        swept = box_points(s)
        output = args.sim_output.read_text() if args.sim_output else run_sim(s, swept)
        walks, all_words = parse_sim(output, swept)
        starts = [p for p in swept if all_words[p][2] and abs(p[0] - SIGMA_HALF) >= tol]
        if not starts:
            raise PlanError(
                "no point of the box is a counterexample in Verilator: there is no path to walk"
            )
        # Only the requests of the counterexample walks go into the table.
        words = {q: all_words[q] for start in starts for q in walks[start]["requests"]}
        complete = False
        output_md5 = hashlib.md5(output.encode()).hexdigest()
        final = (
            f"SIMULATED: a Verilator sweep of all {len(swept)} box points "
            f"(output md5 {output_md5}); "
            "the list is complete as far as the simulation is, not proved"
        )
        list_line = (
            f"# list: Verilator sweep, {len(starts)} start(s) of {len(swept)} points; {final}"
        )
    else:
        starts, list_settings, list_md5 = read_cex_list(args.cex_list, s, rom)
        final, complete = read_final(
            args.final, list_settings, len(starts), args.allow_incomplete, list_md5
        )
        output = args.sim_output.read_text() if args.sim_output else run_sim(s, starts)
        walks, words = parse_sim(output, starts)
        for start in starts:
            _re, _im, below, _ovf, _unf = words[start]
            if not below or abs(start[0] - SIGMA_HALF) < tol:
                raise PlanError(
                    f"0x{start[0]:08x} 0x{start[1]:08x} is in the list but not a counterexample "
                    "in Verilator: the list and this build disagree"
                )
        list_line = (
            f"# list: {args.cex_list.name} md5 {list_md5}, {len(starts)} start(s); "
            f"its last status: {final}"
        )

    name = f"t{s['t_cand']:08x}_r{s['radius_exp']}_s{s['path_steps']}_m{s['em_m']}"
    out_dir = (args.out_dir or PLAN_ROOT / name).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    try:
        plan_rel = (out_dir.resolve() / "plan.tsv").relative_to(REPO)
    except ValueError as error:
        raise PlanError(
            f"--out-dir must be inside {REPO}: the farm reads the plan by its path from zeta/"
        ) from error

    if args.word_proof == "snapshot":
        word_line = (
            f"# words: point jobs from a simulated state {args.snapshot_depth} cycles before "
            "each result (snapshots/); the cycles before it are simulation, not proof"
        )
    else:
        word_line = "# words: point jobs from reset"
    lines = [
        "# rh_path plan, written by formal/em_compositional/rh_path_plan.py plan; do not edit.",
        f"# settings: {settings}",
        list_line,
        word_line,
        "# start\tsigma_raw\tt_raw\tend\tmoves\tcandidate sigma_raw\tcandidate t_raw",
        "# word\tsigma_raw\tt_raw\tz_re\tz_im\tbelow_eps\tovf\tunf",
    ]
    for start in starts:
        end = walks[start]["end"]
        state = (
            "lost"
            if end["lost"]
            else "converged"
            if end["converged"]
            else "done"
            if end["done"]
            else "open"
        )
        lines.append(
            f"start\t0x{start[0]:08x}\t0x{start[1]:08x}\t{state}\t{end['moves']}"
            f"\t0x{end['sigma']:08x}\t0x{end['t']:08x}"
        )
    for point in sorted(words):
        z_re, z_im, below, ovf, unf = words[point]
        lines.append(
            f"word\t0x{point[0]:08x}\t0x{point[1]:08x}\t{word_literal(z_re)}\t{word_literal(z_im)}"
            f"\t{below}\t{ovf}\t{unf}"
        )
    plan_text = "\n".join(lines) + "\n"
    # The three files go together: a run that stops halfway (a snapshot that
    # fails, Ctrl-C) must not leave a new plan.tsv next to an older manifest,
    # whose point jobs would prove other words than the walk job's oracle uses.
    for old in ("plan.tsv", "jobs.tsv", "expected.tsv"):
        (out_dir / old).unlink(missing_ok=True)

    jobs: list[str] = []
    expected: list[str] = []

    def job(env: dict[str, str], expect: list[tuple[str, str]]) -> None:
        jobs.append("\t".join(f"{key}={value}" for key, value in env.items()) + "\n")
        expected.extend(f"{env['ZETA_JOB']}\t{prop}\t{outcome}\n" for prop, outcome in expect)

    # The stage-1 list was made with neither abstraction; so are these jobs.
    common = {
        "ZETA_EPS_EXP": str(s["eps_exp"]),
        "ZETA_EPS_FROM_RE_ONEHALF_EXP": str(s["eps1_exp"]),
        "ZETA_EM_M": str(s["em_m"]),
        "ZETA_ASSUME_MUL": "0",
        "ZETA_RESET_ZERO": "0",
    }
    snapshots = {}
    if args.word_proof == "snapshot":
        print(
            f"{len(words)} snapshot(s), {args.snapshot_depth} cycles before each result:",
            flush=True,
        )
        snapshots = make_snapshots(
            s, words, sorted(words), args.snapshot_depth, out_dir / "snapshots", args.parallel
        )
    elif (out_dir / "snapshots").is_dir():
        for stale in (out_dir / "snapshots").glob("p*_*_d*.sv"):
            stale.unlink()
    for point in sorted(words):
        z_re, z_im, below, ovf, unf = words[point]
        cex = below and abs(point[0] - SIGMA_HALF) >= tol
        expect = [
            (prop, "pass")
            for prop in gen_jobs.E2E_ASSERTS
            if prop not in ("ap_flags_clear", "ap_result_normalized")
        ]
        expect += [
            ("ap_flags_clear", "cex" if ovf or unf else "pass"),
            ("ap_result_normalized", "pass" if normalized(z_re) and normalized(z_im) else "cex"),
            ("ap_matches_golden", "pass"),
            ("ap_small_implies_near_half", "cex" if cex else "pass"),
            ("cp_result", "covered"),
            ("cp_small_result", "covered" if below else "uncovered"),
        ]
        snap_env = {}
        if point in snapshots:
            expect += [
                ("ap_snapshot_matches_sim", "pass"),
                ("cp_snapshot_result", "covered"),
                ("cp_one_request_done", "covered"),
            ]
            snap_env = {"ZETA_SNAPSHOT": str(snapshots[point].resolve().relative_to(REPO))}
        else:
            expect.extend((prop, "pass") for prop in gen_jobs.REQUEST_ASSERTS)
        job(
            {
                "ZETA_KIND": "e2e",
                "ZETA_JOB": f"{name}_p{point[0]:08x}_{point[1]:08x}"
                + (f"_d{args.snapshot_depth}" if snap_env else ""),
                "ZETA_SIGMA_LO": f"32'h{point[0]:08x}",
                "ZETA_SIGMA_HI": f"32'h{point[0]:08x}",
                "ZETA_T_LO": f"32'h{point[1]:08x}",
                "ZETA_T_HI": f"32'h{point[1]:08x}",
                **common,
                **snap_env,
                "ZETA_EXPECT_RE": word_literal(z_re),
                "ZETA_EXPECT_IM": word_literal(z_im),
                "ZETA_EXPECT_EM_M": str(s["em_m"]),
            },
            expect,
        )

    ends = [walks[start]["end"] for start in starts]
    finished = [end for end in ends if end["done"]]
    lost = any(end["lost"] for end in ends)
    on_line = all(abs(end["sigma"] - SIGMA_HALF) < tol for end in finished)
    one = all(end["sigma"] == SIGMA_HALF and end["t"] == s["t_cand"] for end in finished)
    # The oracle replays each listed word and its flags.
    flagged = any(word[3] or word[4] for word in words.values())
    denormal = any(not (normalized(word[0]) and normalized(word[1])) for word in words.values())
    expect = [
        (prop, "pass")
        for prop in gen_jobs.E2E_ASSERTS
        if prop not in ("ap_flags_clear", "ap_result_normalized")
    ] + [
        ("ap_flags_clear", "cex" if flagged else "pass"),
        ("ap_result_normalized", "cex" if denormal else "pass"),
        ("ap_oracle_hit", "pass"),
        ("ap_path_request_order", "pass"),
        ("ap_path_completes", "pass"),
        ("ap_path_not_lost", "cex" if lost else "pass"),
        ("ap_path_ends_on_line", "pass" if on_line else "cex"),
        ("ap_path_one_candidate", "pass" if one else "cex"),
        ("ap_path_descends", "observe"),
        ("cp_result", "covered"),
        ("cp_path_start_cex", "covered"),
        ("cp_path_done", "covered" if finished else "uncovered"),
        (
            "cp_path_converged",
            "covered" if any(end["converged"] for end in finished) else "uncovered",
        ),
        ("cp_path_moved", "covered" if any(end["moves"] for end in finished) else "uncovered"),
        (
            "cp_path_cex_on_line",
            "covered" if any(end["sigma"] == SIGMA_HALF for end in finished) else "uncovered",
        ),
        ("cp_path_lost", "covered" if lost else "uncovered"),
    ]
    job(
        {
            "ZETA_KIND": "e2e",
            "ZETA_JOB": f"{name}_walk",
            "ZETA_RH_PATH": "1",
            "ZETA_PATH_STEPS": str(s["path_steps"]),
            "ZETA_PATH_CANDIDATE_T": f"32'h{s['t_cand']:08x}",
            "ZETA_SIGMA_LO": f"32'h{s['sigma_lo']:08x}",
            "ZETA_SIGMA_HI": f"32'h{s['sigma_hi']:08x}",
            "ZETA_T_LO": f"32'h{s['t_lo']:08x}",
            "ZETA_T_HI": f"32'h{s['t_hi']:08x}",
            **common,
            "ZETA_PATH_PLAN": str(plan_rel),
        },
        expect,
    )
    for file, text in (
        ("jobs.tsv", "".join(jobs)),
        ("expected.tsv", "".join(expected)),
        ("plan.tsv", plan_text),
    ):
        temporary = out_dir / f"{file}.tmp"
        temporary.write_text(text, encoding="ascii")
        os.replace(temporary, out_dir / file)

    fired = sum(1 for start in starts if walks[start]["fired"])
    print(f"{len(starts)} start(s), {len(words)} distinct request(s) -> {out_dir}")
    print(
        f"  {len(finished)} finished, {sum(e['lost'] for e in ends)} lost; on the line: {on_line}; "
        f"all at the candidate: {one}; runs with an assertion message: {fired}"
    )
    print(f"  list status: {final}")
    print(f"  {word_line[2:]}")
    if not complete:
        print("  WARNING: the list is not proven complete; the plan covers the listed starts only")
    return 0


def read_plan(path: Path) -> tuple[str, list[Point], dict[Point, PlanWord]]:
    settings = None
    starts: list[Point] = []
    words: dict[Point, PlanWord] = {}
    for number, raw in enumerate(path.read_text(encoding="ascii").splitlines(), 1):
        if raw.startswith("# settings: "):
            settings = raw[len("# settings: ") :]
            continue
        if not raw or raw.startswith("#"):
            continue
        fields = raw.split("\t")
        try:
            point = (int(fields[1], 16), int(fields[2], 16))
            if fields[0] == "start" and len(fields) == 7:
                starts.append(point)
                continue
            if fields[0] == "word" and len(fields) == 8:
                z_re = int(fields[3].removeprefix("87'h"), 16)
                z_im = int(fields[4].removeprefix("87'h"), 16)
                if point in words or z_re >> MPW or z_im >> MPW:
                    raise ValueError
                words[point] = (z_re, z_im, int(fields[6]), int(fields[7]))
                continue
        except (IndexError, ValueError):
            pass
        raise PlanError(f"{path}:{number}: not a plan line: {raw!r}")
    if settings is None or not starts:
        raise PlanError(f"{path}: no settings line or no start")
    unlisted = [p for p in starts if p not in words]
    if unlisted:
        raise PlanError(f"{path}: start 0x{unlisted[0][0]:08x} 0x{unlisted[0][1]:08x} has no word")
    return settings, starts, words


def write_oracle(args: argparse.Namespace) -> int:
    settings, starts, words = read_plan(args.plan)
    if settings != args.settings:
        raise PlanError(
            f"{args.plan} was made for other settings.\n  plan: {settings}\n  run:  {args.settings}"
        )
    digest = hashlib.md5(args.plan.read_bytes()).hexdigest()
    cases = "\n".join(
        f"      64'h{sigma:08x}_{t:08x}: return {{1'b1, 1'b{ovf}, 1'b{unf}, "
        f"{word_literal(z_re)}, {word_literal(z_im)}}};"
        for (sigma, t), (z_re, z_im, ovf, unf) in sorted(words.items())
    )
    start_cases = ",\n      ".join(f"64'h{sigma:08x}_{t:08x}" for sigma, t in starts)
    text = f"""// Generated by formal/em_compositional/rh_path_plan.py oracle; do not edit.
// plan {args.plan} md5 {digest}
// settings: {settings}
// {len(starts)} start(s), {len(words)} word(s). Stage 3 of the RH path proof: in
// place of euler_maclaurin_top, answer each request with the word listed for
// its point (stage 2 proves the RTL gives it), after the harness's entry and
// Bernoulli streams are done, as the datapath would.
module zeta_path_oracle (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        start_valid,
    output logic        start_ready,
    input  logic [31:0] sigma_in,
    input  logic [31:0] t_in,
    output logic        entry_ready,
    output logic        bern_ready,
    input  logic        streams_done,
    input  logic        cfg_open,
    input  logic [31:0] cfg_sigma,
    input  logic [31:0] cfg_t,
    output logic        out_valid,
    output logic [86:0] z_re,
    output logic [86:0] z_im,
    output logic        ovf,
    output logic        unf
);
  // {{listed, ovf, unf, z_re, z_im}} of a point; 0 when it is not listed.
  function automatic logic [176:0] word_of(input logic [31:0] sigma, input logic [31:0] t);
    case ({{sigma, t}})
{cases}
      default: return '0;
    endcase
  endfunction

  function automatic logic is_start(input logic [31:0] sigma, input logic [31:0] t);
    case ({{sigma, t}})
      {start_cases}: return 1'b1;
      default: return 1'b0;
    endcase
  endfunction

  logic inflight;
  logic [31:0] sigma_q, t_q;
  logic [176:0] answer, incoming;

  assign start_ready = !inflight;
  assign entry_ready = 1'b1;
  assign bern_ready = 1'b1;
  assign out_valid = inflight && streams_done;
  assign answer = word_of(sigma_q, t_q);
  assign incoming = word_of(sigma_in, t_in);
  assign ovf = answer[175];
  assign unf = answer[174];
  assign z_re = answer[173:87];
  assign z_im = answer[86:0];

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      inflight <= 1'b0;
      sigma_q <= '0;
      t_q <= '0;
    end else if (start_valid && start_ready) begin
      inflight <= 1'b1;
      sigma_q <= sigma_in;
      t_q <= t_in;
    end else if (out_valid) begin
      inflight <= 1'b0;
    end
  end

  // Every request of every walk is a listed point, so no unproved word is used.
  ap_oracle_hit: assert property (@(posedge clk) disable iff (!rst_n)
      start_valid && start_ready |-> incoming[176]);
  // The start is one of the listed counterexamples.
  a_oracle_start: assume property (@(posedge clk) disable iff (!rst_n)
      cfg_open |-> is_start(cfg_sigma, cfg_t));
endmodule
"""
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(text, encoding="ascii")
    print(
        f"zeta_path_oracle: {len(starts)} start(s), {len(words)} word(s), "
        f"plan md5 {digest} -> {args.out}"
    )
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)
    plan = sub.add_parser("plan", help="walk every listed start in Verilator and write the plan")
    plan.add_argument(
        "--sweep",
        action="store_true",
        help="take the starts from a Verilator sweep of every box point (not proved complete)",
    )
    plan.add_argument("--cex-list", type=Path, help="stage cex's list (<job>.cex.tsv)")
    plan.add_argument("--final", type=Path, help="stage cex's last status (<job>.final.tsv)")
    plan.add_argument(
        "--word-proof",
        choices=("snapshot", "reset"),
        default="snapshot",
        help="point jobs from a simulated state (default) or from reset",
    )
    plan.add_argument("--snapshot-depth", type=int, default=200, metavar="D")
    plan.add_argument(
        "--parallel", type=int, default=2, help="snapshot simulations at a time (default 2)"
    )
    plan.add_argument(
        "--allow-incomplete",
        action="store_true",
        help="accept a list whose last status is not proven (recorded in plan.tsv)",
    )
    plan.add_argument("--t-cand", type=lambda v: int(v, 0), default=0xE227D)
    plan.add_argument("--radius-exp", type=int, default=1)
    plan.add_argument("--path-steps", type=int, default=1)
    plan.add_argument("--em-m", type=int, default=2)
    plan.add_argument("--out-dir", type=Path)
    plan.add_argument("--sim-output", type=Path)
    oracle = sub.add_parser("oracle", help="write zeta_path_oracle for a plan")
    oracle.add_argument("--plan", type=Path, required=True)
    oracle.add_argument("--out", type=Path, required=True)
    oracle.add_argument("--settings", required=True)
    args = parser.parse_args()
    if args.command == "plan":
        if args.sweep == bool(args.cex_list or args.final) or (
            not args.sweep and not (args.cex_list and args.final)
        ):
            parser.error("plan needs --sweep, or both --cex-list and --final")
        if args.sweep and args.allow_incomplete:
            parser.error(
                "--allow-incomplete applies to --cex-list; a sweep is never proved complete"
            )
        if not 1 <= args.snapshot_depth <= 2000 or not 1 <= args.parallel <= 8:
            parser.error("--snapshot-depth 1..2000 and --parallel 1..8")
    try:
        return build_plan(args) if args.command == "plan" else write_oracle(args)
    except PlanError as error:
        print(f"rh_path_plan.py: {error}", file=sys.stderr)
        return 1
    except OSError as error:
        print(f"rh_path_plan.py: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    if sys.version_info < (3, 9):  # noqa: UP036 - standalone farm script
        sys.exit("rh_path_plan.py needs Python 3.9 or newer")
    sys.exit(main())
