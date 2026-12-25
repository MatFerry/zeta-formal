#!/usr/bin/env python3
"""Summarize Jasper logs, reports or six-column zeta TSVs, including partial files.

Python 3.9+. Read only. Exit status indicates file access, never proof closure.
"""

import argparse
import re
from collections import Counter
from pathlib import Path
from typing import Iterable

FIELD = re.compile(r"^\s*(Name|Type|Result|Bound|Time|Engine)\s*:\s*(.+?)\s*$")
COMPACT = re.compile(
    r"^\s*\[\d+\]\s+(\S+)\s+(\w+)\s+(\S+)\s+"
    r"(Infinite|\d+(?:\s*-\s*\d*)?)\s+([\d.]+)\s*s\s*$"
)
PEAK = re.compile(
    r"(Last recorded RSS memory usage:.*?peak|Peak resident set memory usage for this session:)"
    r"\s*(\d+(?:\.\d+)?)\s*([KMGT]?i?B)\b", re.I
)
STALL = re.compile(r"(\S+):.*Engine job unresponsive for\s+(\d+)s", re.I)
RECOVERY = re.compile(r"Engine job responsive again after\s+(\d+)s", re.I)
GRID_FIELDS = {
    "engines started": "engines",
    "engine jobs started": "jobs_started",
    "times jobs hit internal limit": "internal_limits",
    "jobs terminated by a signal": "signaled",
    "jobs where 1 minute load exceeded core count": "load_gt_cores",
}
LIMIT = re.compile(
    r"EPF060|reached internal limit|out of memory|memory bound|memory limit exceeded"
    r"|no further gain", re.I
)


def summarize(lines: Iterable[str]) -> None:
    rows: dict[str, dict[str, str]] = {}
    peaks: dict[tuple[str, str], float] = {}
    stalls: Counter[str] = Counter()
    recoveries: list[int] = []
    longest = 0
    flags: set[str] = set()
    grid: dict[str, str] = {}
    counts: dict[str, str] = {}
    category = ""
    row: dict[str, str] = {}

    for line in lines:
        if line.strip() == "DETAILED RESULTS":
            # Never complete an interrupted report with rows from an older run.
            rows.clear()
            counts.clear()
            category = ""
            row = {}
        if re.fullmatch(r"\s*\[\d+\]\s*", line):
            row = {}
        if m := FIELD.match(line):
            key, value = m.groups()
            if key == "Name":
                row = {}
                rows[value] = row
            else:
                row[key] = value
            continue
        if m := COMPACT.match(line):
            name, result, engine, bound, seconds = m.groups()
            rows[name] = dict(Result=result, Engine=engine, Bound=bound.strip(), Time=seconds + " s")
            continue
        parts = line.rstrip("\r\n").split("\t")
        if len(parts) == 6 and parts[2].lower() in {"assert", "cover", "assume"}:
            job, name, kind, result, length, seconds = parts
            rows[f"{job}/{name}"] = dict(Type=kind, Result=result, Min=length, Time=seconds)
            continue
        if m := PEAK.search(line):
            scope = "job" if m[1].lower().startswith("last") else "session"
            key_unit = (scope, m[3])
            peaks[key_unit] = max(peaks.get(key_unit, 0), float(m[2]))
        if "unresponsive" in line.lower() and (m := STALL.search(line)):
            stalls[m[1]] += 1
            longest = max(longest, int(m[2]))
        if m := RECOVERY.search(line):
            recoveries.append(int(m[1]))
        if m := LIMIT.search(line):
            flags.add(m[0])
        if "Received request to exit from the console" in line or "interrupted" in line.lower():
            flags.add("interruption")
        if m := re.search(r"Exiting the analysis session with status (\d+)", line):
            grid["exit"] = m[1]
        if m := re.search(r"ProofGrid utilization:\s*([\d.]+%).*slot-seconds:\s*([\d.]+)", line):
            grid.update(utilization=m[1], slot_seconds=m[2])
        key, _, value = line.partition(":")
        if key.strip() in GRID_FIELDS and value.strip().isdigit():
            field = GRID_FIELDS[key.strip()]
            grid[field] = value.strip()
            if field == "internal_limits" and int(value):
                flags.add("internal limit")
        if m := re.match(r"\s*(assertions|covers)\s*:\s*(\d+)", line):
            category = m[1]
            counts[category] = m[2]
        elif category and (m := re.match(r"\s*-\s*(\w+(?: \(\w+\))?)\s*:\s*([1-9]\d*)", line)):
            counts[category] += f"  {m[1]}={m[2]}"

    rss = "  ".join(
        f"{scope}={value:g} {unit}" for (scope, unit), value in peaks.items()
    )
    print("  Reported RSS peaks (maximum observed per scope):", rss or "unreported")
    if stalls:
        print(
            f"  Unresponsive warnings={sum(stalls.values())}  longest_at_warning={longest}s ",
            "  ".join(f"{key}={n}" for key, n in stalls.items()),
        )
    if recoveries:
        print(f"  Responsive again={len(recoveries)}  longest_at_recovery={max(recoveries)}s")
    if grid:
        print("  Run:", "  ".join(f"{k}={v}" for k, v in grid.items()))
    if flags:
        print("  CAUTION:", ", ".join(sorted(flags)), "— process exit does not establish proof.")
    for category, values in counts.items():
        print(f"  {category}={values}")

    preconditions: Counter[str] = Counter()
    assumptions = []
    printed = False
    for name, row in rows.items():
        if ":precondition" in name:
            preconditions[row.get("Result", "?")] += 1
        elif row.get("Type", "").lower() == "assume":
            assumptions.append(name)
        else:
            result = row.get("Result") or "?"
            bound = "bound=" + row.get("Bound", "?")
            if "Min" in row:
                bound = "min_length=" + (row["Min"] or "?")
            print(f"  {name}  {result}  {bound}  {row.get('Engine', '?')}  {row.get('Time') or '?'}")
            printed = True
    if assumptions:
        products = sum(".a_mul_" in a or a.endswith(".a_tile_product") for a in assumptions)
        print(f"  Listed assumptions={len(assumptions)}  a_mul_*/a_tile_product={products}")
    if preconditions:
        print("  Preconditions:", "  ".join(f"{k}={v}" for k, v in preconditions.items()))
    if not printed:
        print("  No named assertion or cover rows reported.")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", nargs="+", type=Path)
    errors = 0
    for path in parser.parse_args().files:
        print(f"\n{path}")
        try:
            with path.open(encoding="utf-8", errors="replace") as stream:
                summarize(stream)
        except OSError as exc:
            print(f"  {exc}")
            errors = 1
    return errors


if __name__ == "__main__":
    raise SystemExit(main())
