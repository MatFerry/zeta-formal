#!/usr/bin/env python3
"""Compare matched, single-goal trials at a common time horizon. Python 3.9+."""
import argparse
import csv
from collections import Counter, defaultdict
from dataclasses import dataclass
import itertools
from math import isfinite
from pathlib import Path
import statistics

FIELDS = "cohort pair variant goal status elapsed_s slot_s peak_job_gib cap_gib".split()
SUCCESS = {"prove": "proved", "cover": "covered"}
FAILED = {"prove": "cex", "cover": "unreachable"}
INCOMPLETE = {"timeout", "stopped", "open", "lost"}
HARD = {"oom", "limit"}


def number(s, optional=False):
    if optional and s in ("", "-"):
        return None
    n = float(s)
    if n < 0 or not isfinite(n):
        raise ValueError(f"Bad measurement {s!r}")
    return n


@dataclass(frozen=True)
class Trial:
    cohort: str
    pair: str
    variant: str
    goal: str
    status: str
    elapsed: float
    slots: float
    peak: float
    cap: float

    def outcome(self, budget):
        if self.status == SUCCESS[self.goal] and self.elapsed <= budget:
            return 1
        if self.elapsed >= budget or self.status in HARD or self.status == FAILED[self.goal]:
            return 0
        # The trial was interrupted before the horizon. Its eventual result is unknown.
        return None


def read(f):
    r = csv.DictReader(f, delimiter="\t")
    if r.fieldnames != FIELDS:
        raise ValueError("Expected TSV header " + "\t".join(FIELDS))
    seen, pairs, trials = set(), {}, []
    for row in r:
        if None in row or None in row.values():
            raise ValueError(f"Incomplete or extra fields at line {r.line_num}")
        c, p, v, g, s = [row[k].strip() for k in FIELDS[:5]]
        if not (c and p and v) or g not in SUCCESS or s not in INCOMPLETE | HARD | {SUCCESS[g], FAILED[g]}:
            raise ValueError(f"Bad labels or verdict at line {r.line_num}")
        if (c, p, v) in seen:
            raise ValueError(f"Duplicate trial at line {r.line_num}")
        seen.add((c, p, v))
        t = Trial(c, p, v, g, s, number(row["elapsed_s"]),
                  *[number(row[k], True) for k in FIELDS[6:]])
        if t.cap == 0:
            raise ValueError("cap_gib must be positive or unknown")
        if pairs.setdefault((c, p), (g, t.cap)) != (g, t.cap):
            raise ValueError(f"Goal or memory policy differs within pair {p}")
        trials.append(t)
    return trials


def paired(a, b, horizon):
    counts = Counter()
    ratios = []
    for p in set(a) | set(b):
        if p not in a or p not in b:
            counts["absent"] += 1
            continue
        x, y = a[p], b[p]
        left, right = x.outcome(horizon), y.outcome(horizon)
        if left is None or right is None:
            counts["unknown"] += 1
        elif left and right:
            counts["both"] += 1
            if x.elapsed and y.elapsed:
                ratios.append(x.elapsed/y.elapsed)
        elif left:
            counts["left"] += 1
        elif right:
            counts["right"] += 1
        else:
            counts["neither"] += 1
    return counts, ratios


def summarize(trials, budget):
    if not trials:
        return ["No trials. Cannot estimate the solve fraction or a speedup."]
    groups = defaultdict(lambda: defaultdict(dict))
    for t in trials:
        groups[(t.cohort, t.goal)][t.variant][t.pair] = t
    text = [f"Observed outcomes by {budget:g}s. Local results only. Ranges include unknowns."]
    for (cohort, goal), modes in sorted(groups.items()):
        text.append(f"\n{cohort} / {goal}")
        for v, rows in sorted(modes.items()):
            n = len(rows)
            out = Counter(t.outcome(budget) for t in rows.values())
            hit, unknown = out[1], out[None]
            counts = Counter(t.status for t in rows.values())
            slots = [t.slots for t in rows.values() if t.slots is not None]
            peak = [t.peak for t in rows.values() if t.peak is not None]
            warn = sum(t.peak is not None and t.cap and t.peak >= .8*t.cap or False for t in rows.values())
            rss = f"{max(peak):.2f}" if peak else "?"
            hours = f"{sum(slots)/3600:.3f}" if slots else "?"
            text.append(f"  {v}  {hit}/{n} hits, {unknown} unknown, possible fraction "
                        f"[{hit/n:.1%}, {(hit+unknown)/n:.1%}]  {dict(counts)}")
            text.append(f"    recorded spend {hours} slot-h ({len(slots)}/{n}), "
                        f"largest job {rss} GiB ({len(peak)}/{n}), >=80% of known cap {warn}")
        for left, right in itertools.combinations(sorted(modes), 2):
            c, ratios = paired(modes[left], modes[right], budget)
            paircounts = " ".join(f"{k}={c[k]}" for k in ("left","right","both","neither","unknown","absent"))
            ratio = f"{statistics.median(ratios):.3g}" if ratios else "?"
            text.append(f"  {left} vs {right}  {paircounts}  median seconds ratio left/right "
                        f"{ratio} on {len(ratios)} positive-time joint hits")
    return text


def self_test():
    from io import StringIO
    head = "\t".join(FIELDS) + "\n"
    buf = head + "\n".join(f"demo\t{i}\t{v}\tprove\t{s}\t{e}\t-\t9\t10"
                           for i, row in enumerate([(("proved", 300), ("proved", 100)),
                                                    (("timeout", 300), ("proved", 100)),
                                                    (("stopped", 20), ("oom", 20)),
                                                    (("cex", 2), ("limit", 3))])
                           for v, (s, e) in zip(["A", "B"], row))
    trials = read(StringIO(buf))
    results = "\n".join(summarize(trials, 300))
    assert "left=0 right=1 both=1 neither=1 unknown=1 absent=0" in results
    assert "[25.0%, 50.0%]" in results and "left/right 3 " in results
    assert trials[2].outcome(301) is None and trials[0].outcome(299) == 0
    assert read(StringIO(head)) == []
    for bad in (buf + "\n" + buf.splitlines()[1], buf.replace("proved", "covered"),
                buf.replace("300", "nan"), buf.replace("9\t10", "9\t12", 1)):
        try:
            read(StringIO(bad))
        except ValueError:
            continue
        raise AssertionError("invalid input accepted")
    print("PASS synthetic tests for matching, budgets, interruptions, limits, ratios and invalid data")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tsv", type=Path, nargs="?", default=Path(__file__).with_name("trials.tsv"))
    parser.add_argument("--budget", type=int, default=900)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        return self_test()
    if args.budget < 1:
        parser.error("Use a positive horizon in seconds")
    try:
        with args.tsv.open(newline="") as f:
            print("\n".join(summarize(read(f), args.budget)))
    except (OSError, ValueError) as e:
        parser.error(str(e))


if __name__ == "__main__":
    main()
