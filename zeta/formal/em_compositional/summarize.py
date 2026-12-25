"""Compare JasperGold results with the expectations written by gen_jobs.py.

    python3 formal/em_compositional/summarize.py [results_dir ...] [-v]

Reads <job>.tsv files written by run.tcl (job, property, type, status, trace
length, time) and the session's snapshot of expected.tsv. Property names
are matched on their last hierarchical component.

A suite run in shards (run_suite.tcl ZETA_SUITE_SHARD=<k>/<n>) leaves n
directories, each with shard.txt and the whole manifest's expectations in
expected_all.tsv. The suite.sha256 stamps must identify the same proof inputs.
Give all n: the comparison then uses expected_all.tsv, and
is refused unless the directories are shards 1 to n of one manifest, each
once. Given only some of them, the cases of the others count as not run.

Exit status: 0 every expectation is met; 1 a contradiction, a property missing
from a finished case, or a counterexample on a property without an
expectation; 2 incomplete results, or results of a case that expected.tsv does
not name; 3 unusable input.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path
from typing import NoReturn

REPO = Path(__file__).resolve().parents[2]
OUT = REPO / "sim_build" / "zeta_compositional"

# Jasper status words, grouped. Anything else counts as open.
PROVEN = {"proven"}
FAILED = {"cex"}
COVERED = {"covered"}
UNREACHABLE = {"unreachable"}


def fail(message: str) -> NoReturn:
    print(f"summarize.py: {message}", file=sys.stderr)
    sys.exit(3)


def verdict(expected: str, status: str) -> str:
    status = status.strip().lower()
    if expected == "pass":
        return "ok" if status in PROVEN else "CONTRADICTS" if status in FAILED else "open"
    if expected == "cex":
        return "ok" if status in FAILED else "CONTRADICTS" if status in PROVEN else "open"
    if expected == "covered":
        return "ok" if status in COVERED else "CONTRADICTS" if status in UNREACHABLE else "open"
    if expected == "uncovered":
        return "ok" if status in UNREACHABLE else "CONTRADICTS" if status in COVERED else "open"
    if expected == "observe" and status in PROVEN | FAILED | COVERED | UNREACHABLE:
        return "observed"
    return "open"


def read_shards(dirs: list[Path]) -> Path | None:
    """The expected_all.tsv of a complete-or-partial set of shard directories, or None."""
    marked = [d for d in dirs if (d / "shard.txt").is_file()]
    if not marked:
        if len(dirs) > 1:
            fail("several result directories require shards of one suite (shard.txt)")
        return None
    if len(marked) != len(dirs):
        fail("mix of shard and non-shard results directories")
    seen: dict[int, Path] = {}
    sizes = set()
    identities = set()
    for d in dirs:
        stamp = d / "suite.sha256"
        identity = stamp.read_text().strip() if stamp.is_file() else ""
        if not re.fullmatch(r"[a-f0-9]{64}", identity):
            fail(f"{stamp}: missing or invalid proof input digest, rerun the shard")
        identities.add(identity)
        words = (d / "shard.txt").read_text().split()
        if (
            len(words) != 2
            or not all(w.isdigit() for w in words)
            or not 1 <= int(words[0]) <= int(words[1])
        ):
            fail(f"{d / 'shard.txt'}: expected '<k> <n>'")
        k, n = int(words[0]), int(words[1])
        sizes.add(n)
        if k in seen:
            fail(f"{seen[k]} and {d} are both shard {k}")
        seen[k] = d
    if len(identities) != 1:
        fail("the shards used different proof inputs or settings (suite.sha256 differs)")
    if len(sizes) != 1:
        fail(f"the directories are shards of different splits: n = {sorted(sizes)}")
    whole = {
        (d / "expected_all.tsv").read_bytes() if (d / "expected_all.tsv").is_file() else None
        for d in dirs
    }
    if None in whole:
        fail("a shard directory has no expected_all.tsv")
    if len(whole) != 1:
        fail("the shard directories come from different manifests (expected_all.tsv differs)")
    n = sizes.pop()
    absent = sorted(set(range(1, n + 1)) - set(seen))
    if absent:
        missing = ", ".join(map(str, absent))
        print(f"Shards not given: {missing} of {n}; their cases count as not run")
    return dirs[0] / "expected_all.tsv"


def main() -> None:
    args = [arg for arg in sys.argv[1:] if arg != "-v"]
    if any(arg.startswith("-") for arg in args):
        fail("usage: summarize.py [results_dir ...] [-v]")
    dirs = [Path(arg) for arg in args] if args else [OUT / "results"]
    for results_dir in dirs:
        if not results_dir.is_dir():
            fail(f"results directory does not exist: {results_dir}")
    if len({d.resolve() for d in dirs}) != len(dirs):
        fail("a results directory is given twice")
    expected_path = read_shards(dirs)
    if expected_path is None:
        results_dir = dirs[0]
        expected_path = results_dir / "expected.tsv"
        if not expected_path.is_file():
            expected_path = OUT / "expected.tsv"
    if not expected_path.is_file():
        fail(f"no expected.tsv in {dirs[0]} or {OUT}. Run gen_jobs.py first.")
    expected_rows: list[tuple[str, str, str]] = []
    for number, line in enumerate(expected_path.read_text().splitlines(), 1):
        fields = line.split("\t")
        if len(fields) != 3:
            fail(f"{expected_path}:{number}: expected job, property and outcome, got {line!r}")
        expected_rows.append((fields[0], fields[1], fields[2]))
    results: dict[tuple[str, str], tuple[str, str, str]] = {}
    full_names: dict[tuple[str, str], str] = {}
    jobs_seen = set()
    job_dir: dict[str, Path] = {}
    for path in sorted(p for d in dirs for p in d.glob("*.tsv")):
        if path.name in {"expected.tsv", "jobs.tsv", "expected_all.tsv"}:
            continue
        for line in path.read_text().splitlines():
            fields = line.split("\t")
            if len(fields) != 6:
                continue
            job, name, _type, status, length, time = fields
            if job_dir.setdefault(job, path.parent) != path.parent:
                fail(f"case {job} has results in {job_dir[job]} and {path.parent}")
            jobs_seen.add(job)
            key = (job, name.rsplit(".", 1)[-1])
            if full_names.setdefault(key, name) != name:
                fail(f"{path}: {full_names[key]} and {name} end in the same name")
            results[key] = (status, length, time)

    counts = {"ok": 0, "observed": 0, "open": 0, "CONTRADICTS": 0, "missing": 0, "not run": 0}
    rows = []
    for job, prop, expected in expected_rows:
        if (job, prop) not in results:
            state = "missing" if job in jobs_seen else "not run"
            counts[state] += 1
            rows.append((job, prop, expected, "-", "-", state))
            continue
        status, length, _time = results[(job, prop)]
        state = verdict(expected, status)
        counts[state] += 1
        rows.append((job, prop, expected, status, length, state))

    # Results nobody listed. A counterexample there is a failure all the same,
    # and an unreachable cover (Jasper's ":precondition" covers included) can
    # mean that a proof is vacuous.
    expected_jobs = {job for job, _prop, _expected in expected_rows}
    listed = {(job, prop) for job, prop, _expected in expected_rows}
    unreachable: dict[str, list[str]] = {}
    for (job, prop), (status, length, _time) in sorted(results.items()):
        if job not in expected_jobs or (job, prop) in listed:
            continue
        word = status.strip().lower()
        if word in FAILED:
            counts["CONTRADICTS"] += 1
            rows.append((job, prop, "(none)", status, length, "CONTRADICTS"))
        elif word in UNREACHABLE:
            unreachable.setdefault(prop, []).append(job)
    unknown_jobs = sorted(jobs_seen - expected_jobs)

    width = [max(len(row[i]) for row in rows) for i in range(6)] if rows else [0] * 6
    for row in rows:
        if row[5] != "ok" or "-v" in sys.argv:
            print("  ".join(cell.ljust(width[i]) for i, cell in enumerate(row)).rstrip())
    print(
        f"{counts['ok']} as expected, {counts['observed']} observed, {counts['open']} open, "
        f"{counts['CONTRADICTS']} contradict the expectation, "
        f"{counts['missing']} missing from a finished case, {counts['not run']} not run"
    )
    for prop, jobs in sorted(unreachable.items()):
        more = f" and {len(jobs) - 3} more" if len(jobs) > 3 else ""
        print(f"Unreachable without an expectation: {prop} in {', '.join(jobs[:3])}{more}")
    if unknown_jobs:
        print("Not compared, expected.tsv does not name the case: " + ", ".join(unknown_jobs))
    # Which bound tables each case analyzed (run.tcl writes <job>.rom_bind).
    tables: dict[str, list[str]] = {}
    for path in sorted(p for d in dirs for p in d.glob("*.rom_bind")):
        tables.setdefault(path.read_text().strip().replace("\t", ", "), []).append(path.stem)
    if len(dirs) > 1 and len(tables) > 1:
        fail("the shards used different ROM tables or validation settings")
    for line, jobs in sorted(tables.items()):
        more = f" and {len(jobs) - 3} more" if len(jobs) > 3 else ""
        print(f"Tables {line}: {', '.join(jobs[:3])}{more}")
    if counts["CONTRADICTS"] or counts["missing"]:
        sys.exit(1)
    if counts["open"] or counts["not run"] or unknown_jobs or not rows:
        sys.exit(2)


if __name__ == "__main__":
    main()
