"""The split RH path proof: from the counterexample list to the path plan.

    python3 formal/em_compositional/rh_path_plan.py plan --cex-list FILE
        --final FILE [--allow-incomplete] [--t-cand 0xe227d] [--radius-exp 1]
        [--path-steps 1] [--em-m 2] [--out-dir DIR] [--sim-output FILE]
    python3 formal/em_compositional/rh_path_plan.py oracle --plan FILE
        --out FILE --settings LINE

run_rh_path.tcl walks a Newton path from a start that is free in a box
around one candidate zero. Proved in one piece that is three transactions of
2,668 cycles from reset with symbolic inputs, which did not close. The split:

  1. stage = cex in run_rh_path.tcl: the counterexample loop of run.tcl on
     ap_small_implies_near_half over the same box (a window run, no path)
     lists every off-line point with a small result, <job>.cex.tsv. Its last
     status (<job>.final.tsv) says whether the list is complete: proven means
     no further point fails.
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


class PlanError(Exception):
    pass


def box_settings(t_cand: int, radius_exp: int, path_steps: int, em_m: int) -> dict:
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
        raise PlanError(f"radius_exp {radius_exp} gives eps_exp {eps_exp}; the path needs -10 or less")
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


def settings_line(s: dict, rom: str) -> str:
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


def read_cex_list(path: Path, s: dict, rom: str) -> tuple[list[tuple[int, int]], dict]:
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
    points: list[tuple[int, int]] = []
    for number, raw in enumerate(path.read_text(encoding="ascii").splitlines(), 1):
        line = raw.strip()
        if line.startswith("# settings:"):
            fields = dict(word.split("=", 1) for word in line[len("# settings:"):].split())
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
    wrong = {key: (found.get(key), value) for key, value in want.items() if found.get(key) != value}
    if wrong:
        detail = ", ".join(f"{key}: list {have!r}, plan {need!r}" for key, (have, need) in wrong.items())
        raise PlanError(f"{path} was made with other settings ({detail})")
    if not points:
        raise PlanError(f"{path} lists no counterexample: there is no path to walk")
    for sigma, t in points:
        if not (s["sigma_lo"] <= sigma <= s["sigma_hi"] and s["t_lo"] <= t <= s["t_hi"]):
            raise PlanError(f"{path}: 0x{sigma:08x} 0x{t:08x} is outside the box")
    return points, found


def read_final(path: Path, list_settings: dict, count: int, allow_incomplete: bool) -> tuple[str, bool]:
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
    if not fields[1].endswith("ap_small_implies_near_half"):
        raise PlanError(f"{path}: the status of {fields[1]!r}, not of ap_small_implies_near_half")
    if not fields[7].startswith("settings:"):
        raise PlanError(f"{path}: no settings field")
    final_settings = dict(word.split("=", 1) for word in fields[7][len("settings:"):].split())
    if final_settings != list_settings:
        raise PlanError(f"{path} was written by a run with other settings than the list")
    if fields[5] != f"exclusions={count}":
        raise PlanError(f"{path}: {fields[5]}, but the list has {count} point(s): stale, or of another list")
    status = fields[2].strip().lower()
    complete = status == "proven"
    if not complete and not allow_incomplete:
        raise PlanError(f"{path}: the last status is {fields[2]!r}, not proven, so the list may miss "
                        f"counterexamples ({fields[8]}). Continue stage cex, or pass --allow-incomplete.")
    text = f"{fields[2]} ({fields[5]}; {fields[8]})"
    return (text if complete else f"INCOMPLETE: {text}"), complete


def run_sim(s: dict, starts: list[tuple[int, int]]) -> str:
    """Run every start on one Verilator build of the path harness over the box."""
    with tempfile.NamedTemporaryFile("w", suffix=".starts", delete=False) as handle:
        handle.write("".join(f"{sigma:08x} {t:08x}\n" for sigma, t in starts))
        starts_file = handle.name
    env = {
        **os.environ,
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
            ["bash", str(HERE / "sim" / "run_point.sh"), f"{s['sigma_lo']:08x}", f"{s['t_lo']:08x}"],
            cwd=REPO, env=env, capture_output=True, text=True, check=False,
        )
    finally:
        os.unlink(starts_file)
    if result.returncode not in (0, 3):
        raise PlanError(f"run_point.sh stopped with status {result.returncode}:\n{result.stderr[-2000:]}")
    return result.stdout


PATH_REQUEST = re.compile(r"^PATH request sigma_raw=([0-9a-f]+) t_raw=([0-9a-f]+) probe=([01]) move=(\d+)$")
RESULT = re.compile(
    r"^RESULT \d+ .*?z_re=([0-9a-f]+) z_im=([0-9a-f]+) below_eps=([01]) .*?ovf=([01]) unf=([01])\b"
)
PATH_END = re.compile(
    r"^PATH end done=([01]) converged=([01]) lost=([01]) moves=(\d+) "
    r"candidate sigma_raw=([0-9a-f]+) t_raw=([0-9a-f]+)$"
)


def parse_sim(output: str, starts: list[tuple[int, int]]) -> tuple[dict, dict]:
    """Requests and ends per start, and the word of every requested point."""
    walks: dict[tuple[int, int], dict] = {}
    words: dict[tuple[int, int], tuple[int, int, int, int, int]] = {}
    current = None
    pending_request = None
    for raw in output.splitlines():
        line = raw.strip()
        if m := re.fullmatch(r"START ([0-9a-f]{8}) ([0-9a-f]{8})", line):
            current = (int(m[1], 16), int(m[2], 16))
            if current in walks:
                raise PlanError(f"start 0x{current[0]:08x} 0x{current[1]:08x} was run twice")
            walks[current] = {"requests": [], "end": None, "fired": []}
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
                    f"0x{pending_request[0]:08x} 0x{pending_request[1]:08x} gave two different words"
                )
            walks[current]["requests"].append(pending_request)
            pending_request = None
        elif m := PATH_END.match(line):
            walks[current]["end"] = {
                "done": int(m[1]), "converged": int(m[2]), "lost": int(m[3]),
                "moves": int(m[4]), "sigma": int(m[5], 16), "t": int(m[6], 16),
            }
        elif "%Error" in line:
            walks[current]["fired"].append(line)
    missing = [p for p in starts if p not in walks or walks[p]["end"] is None or not walks[p]["requests"]]
    if missing:
        raise PlanError(f"no complete walk in the output for {len(missing)} start(s), "
                        f"first 0x{missing[0][0]:08x} 0x{missing[0][1]:08x}")
    for start in starts:
        if walks[start]["requests"][0] != start:
            raise PlanError(f"the walk from 0x{start[0]:08x} 0x{start[1]:08x} did not request it first")
    return walks, words


def build_plan(args: argparse.Namespace) -> int:
    s = box_settings(args.t_cand, args.radius_exp, args.path_steps, args.em_m)
    rom = rom_md5()
    settings = settings_line(s, rom)
    starts, list_settings = read_cex_list(args.cex_list, s, rom)
    final, complete = read_final(args.final, list_settings, len(starts), args.allow_incomplete)
    output = args.sim_output.read_text() if args.sim_output else run_sim(s, starts)
    walks, words = parse_sim(output, starts)
    tol = tolerance(s["eps1_exp"])
    for start in starts:
        _re, _im, below, _ovf, _unf = words[start]
        if not below or abs(start[0] - SIGMA_HALF) < tol:
            raise PlanError(f"0x{start[0]:08x} 0x{start[1]:08x} is in the list but not a counterexample "
                            "in Verilator: the list and this build disagree")

    name = f"t{s['t_cand']:08x}_r{s['radius_exp']}_s{s['path_steps']}_m{s['em_m']}"
    out_dir = args.out_dir or PLAN_ROOT / name
    out_dir.mkdir(parents=True, exist_ok=True)
    try:
        plan_rel = (out_dir.resolve() / "plan.tsv").relative_to(REPO)
    except ValueError:
        raise PlanError(f"--out-dir must be inside {REPO}: the farm reads the plan by its path from zeta/")

    list_md5 = hashlib.md5(args.cex_list.read_bytes()).hexdigest()
    lines = [
        "# rh_path plan, written by formal/em_compositional/rh_path_plan.py plan; do not edit.",
        f"# settings: {settings}",
        f"# list: {args.cex_list.name} md5 {list_md5}, {len(starts)} start(s); its last status: {final}",
        "# start\tsigma_raw\tt_raw\tend\tmoves\tcandidate sigma_raw\tcandidate t_raw",
        "# word\tsigma_raw\tt_raw\tz_re\tz_im\tbelow_eps\tovf\tunf",
    ]
    for start in starts:
        end = walks[start]["end"]
        state = "lost" if end["lost"] else "converged" if end["converged"] else "done" if end["done"] else "open"
        lines.append(f"start\t0x{start[0]:08x}\t0x{start[1]:08x}\t{state}\t{end['moves']}"
                     f"\t0x{end['sigma']:08x}\t0x{end['t']:08x}")
    for point in sorted(words):
        z_re, z_im, below, ovf, unf = words[point]
        lines.append(f"word\t0x{point[0]:08x}\t0x{point[1]:08x}\t{word_literal(z_re)}\t{word_literal(z_im)}"
                     f"\t{below}\t{ovf}\t{unf}")
    plan_text = "\n".join(lines) + "\n"
    (out_dir / "plan.tsv").write_text(plan_text, encoding="ascii")

    jobs, expected = [], []

    def job(env: dict, expect: list[tuple[str, str]]) -> None:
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
    for point in sorted(words):
        z_re, z_im, below, ovf, unf = words[point]
        cex = below and abs(point[0] - SIGMA_HALF) >= tol
        expect = [(prop, "pass") for prop in gen_jobs.E2E_ASSERTS
                  if prop not in ("ap_flags_clear", "ap_result_normalized")]
        expect += [
            ("ap_flags_clear", "cex" if ovf or unf else "pass"),
            ("ap_result_normalized", "pass" if normalized(z_re) and normalized(z_im) else "cex"),
            ("ap_matches_golden", "pass"),
            ("ap_small_implies_near_half", "cex" if cex else "pass"),
            ("cp_result", "covered"),
            ("cp_small_result", "covered" if below else "uncovered"),
        ]
        job({
            "ZETA_KIND": "e2e",
            "ZETA_JOB": f"{name}_p{point[0]:08x}_{point[1]:08x}",
            "ZETA_SIGMA_LO": f"32'h{point[0]:08x}", "ZETA_SIGMA_HI": f"32'h{point[0]:08x}",
            "ZETA_T_LO": f"32'h{point[1]:08x}", "ZETA_T_HI": f"32'h{point[1]:08x}",
            **common,
            "ZETA_EXPECT_RE": word_literal(z_re), "ZETA_EXPECT_IM": word_literal(z_im),
            "ZETA_EXPECT_EM_M": str(s["em_m"]),
        }, expect)

    ends = [walks[start]["end"] for start in starts]
    finished = [end for end in ends if end["done"]]
    lost = any(end["lost"] for end in ends)
    on_line = all(abs(end["sigma"] - SIGMA_HALF) < tol for end in finished)
    one = all(end["sigma"] == SIGMA_HALF and end["t"] == s["t_cand"] for end in finished)
    # The oracle replays each listed word and its flags.
    flagged = any(word[3] or word[4] for word in words.values())
    denormal = any(not (normalized(word[0]) and normalized(word[1])) for word in words.values())
    expect = [(prop, "pass") for prop in gen_jobs.E2E_ASSERTS
              if prop not in ("ap_flags_clear", "ap_result_normalized")] + [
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
        ("cp_path_converged", "covered" if any(end["converged"] for end in finished) else "uncovered"),
        ("cp_path_moved", "covered" if any(end["moves"] for end in finished) else "uncovered"),
        ("cp_path_cex_on_line", "covered" if any(end["sigma"] == SIGMA_HALF for end in finished)
         else "uncovered"),
        ("cp_path_lost", "covered" if lost else "uncovered"),
    ]
    job({
        "ZETA_KIND": "e2e",
        "ZETA_JOB": f"{name}_walk",
        "ZETA_RH_PATH": "1",
        "ZETA_PATH_STEPS": str(s["path_steps"]),
        "ZETA_PATH_CANDIDATE_T": f"32'h{s['t_cand']:08x}",
        "ZETA_SIGMA_LO": f"32'h{s['sigma_lo']:08x}", "ZETA_SIGMA_HI": f"32'h{s['sigma_hi']:08x}",
        "ZETA_T_LO": f"32'h{s['t_lo']:08x}", "ZETA_T_HI": f"32'h{s['t_hi']:08x}",
        **common,
        "ZETA_PATH_PLAN": str(plan_rel),
    }, expect)
    (out_dir / "jobs.tsv").write_text("".join(jobs), encoding="ascii")
    (out_dir / "expected.tsv").write_text("".join(expected), encoding="ascii")

    fired = sum(1 for start in starts if walks[start]["fired"])
    print(f"{len(starts)} start(s), {len(words)} distinct request(s) -> {out_dir}")
    print(f"  {len(finished)} finished, {sum(e['lost'] for e in ends)} lost; on the line: {on_line}; "
          f"all at the candidate: {one}; runs with an assertion message: {fired}")
    print(f"  list status: {final}")
    if not complete:
        print("  WARNING: the list is not proven complete; the plan covers the listed starts only")
    return 0


def read_plan(path: Path) -> tuple[str, list[tuple[int, int]], dict]:
    settings = None
    starts: list[tuple[int, int]] = []
    words: dict[tuple[int, int], tuple[int, int, int, int]] = {}
    for number, raw in enumerate(path.read_text(encoding="ascii").splitlines(), 1):
        if raw.startswith("# settings: "):
            settings = raw[len("# settings: "):]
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
        raise PlanError(f"{args.plan} was made for other settings.\n  plan: {settings}\n  run:  {args.settings}")
    digest = hashlib.md5(args.plan.read_bytes()).hexdigest()
    cases = "\n".join(
        f"      64'h{sigma:08x}_{t:08x}: return {{1'b1, 1'b{ovf}, 1'b{unf}, {word_literal(z_re)}, {word_literal(z_im)}}};"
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
    print(f"zeta_path_oracle: {len(starts)} start(s), {len(words)} word(s), plan md5 {digest} -> {args.out}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)
    plan = sub.add_parser("plan", help="walk every listed start in Verilator and write the plan")
    plan.add_argument("--cex-list", type=Path, required=True)
    plan.add_argument("--final", type=Path, required=True)
    plan.add_argument("--allow-incomplete", action="store_true",
                      help="accept a list whose last status is not proven (recorded in plan.tsv)")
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
    try:
        return build_plan(args) if args.command == "plan" else write_oracle(args)
    except PlanError as error:
        print(f"rh_path_plan.py: {error}", file=sys.stderr)
        return 1
    except OSError as error:
        print(f"rh_path_plan.py: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    if sys.version_info < (3, 9):
        sys.exit("rh_path_plan.py needs Python 3.9 or newer")
    sys.exit(main())
