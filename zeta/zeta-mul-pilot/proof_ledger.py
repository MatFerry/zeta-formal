#!/usr/bin/env python3
"""Read a block contract ledger. Readiness is an audit result, never signoff."""
from __future__ import annotations

import argparse
import csv
import hashlib
import re
from dataclasses import dataclass
from graphlib import CycleError, TopologicalSorter
from pathlib import Path

FIELDS = "claim owner scope status cover needs evidence guarantee".split()
STATES = {"open", "failed", "reported", "bounded", "simulated", "granted", "reviewed"}
COVERS = {"na", "missing", "covered", "unreachable"}
KEY = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.-]*")


@dataclass(frozen=True)
class Claim:
    claim: str
    owner: str
    scope: str
    status: str
    cover: str
    needs: str
    evidence: str
    guarantee: str

    def bindings(self) -> dict[str, str]:
        result: dict[str, str] = {}
        if self.needs != "-":
            for item in self.needs.split(","):
                key, _, scope = item.partition("@")
                if not KEY.fullmatch(key) or not KEY.fullmatch(scope) or key in result:
                    raise ValueError(f"{self.claim} has invalid or duplicate dependency {item!r}")
                result[key] = scope
        return result

    def local(self, root: Path) -> str:
        # Only a human-reviewed evidence packet can clear an item. Fail closed
        # on stale artifacts. The packet must document what the reviewer saw.
        issues = []
        if self.status != "reviewed":
            issues.append(self.status)
        else:
            name, _, digest = self.evidence.rpartition("#")
            if not name or not re.fullmatch(r"[a-f0-9]{64}", digest):
                raise ValueError(f"{self.claim} needs reviewed evidence as file#sha256")
            path = root / name
            if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
                issues.append("missing or changed evidence")
        if self.cover not in {"na", "covered"}:
            issues.append(f"cover {self.cover}")
        return ", ".join(issues)


def read(path: Path) -> dict[str, Claim]:
    claims = {}
    with path.open(encoding="utf-8", newline="") as stream:
        lines = csv.reader(stream, delimiter="\t", strict=True)
        if next(lines, None) != FIELDS:
            raise ValueError(f"expected TSV header {' '.join(FIELDS)}")
        for i, row in enumerate(lines, 2):
            if len(row) != len(FIELDS) or any(not s.strip() or s != s.strip() for s in row):
                raise ValueError(f"line {i} has empty, padded or malformed fields")
            c = Claim(*row)
            if not KEY.fullmatch(c.claim) or not KEY.fullmatch(c.scope) or c.claim in claims:
                raise ValueError(f"line {i} has invalid scope or duplicate/invalid claim")
            if c.status not in STATES or c.cover not in COVERS:
                raise ValueError(f"line {i} has unknown status or cover")
            claims[c.claim] = c
    if not claims:
        raise ValueError("empty ledger")
    return claims


def audit(claims: dict[str, Claim], root: Path, goal: str | None = None):
    graph = {}
    for key, row in claims.items():
        edges = row.bindings()
        for dep, expected in edges.items():
            if dep not in claims:
                raise ValueError(f"{key} needs absent provider {dep}")
            if claims[dep].scope != expected:
                raise ValueError(f"{key} expects {dep}@{expected}, got {dep}@{claims[dep].scope}")
        graph[key] = list(edges)
    try:
        order = list(TopologicalSorter(graph).static_order())
    except CycleError as error:
        raise ValueError("circular assumptions " + " -> ".join(error.args[1])) from None

    if goal is not None and goal not in graph:
        raise ValueError(f"unknown goal {goal}")
    # Restrict evidence reads to the selected subgraph. Validate topology globally.
    wanted = {goal} if goal else set(graph)
    for key in reversed(order):
        if key in wanted:
            wanted.update(graph[key])
    local, blocked, frontier = {}, set(), []
    for key in order:
        if key in wanted:
            local[key] = claims[key].local(root)
            if any(d in blocked for d in graph[key]):
                blocked.add(key)
            elif local[key]:
                blocked.add(key)
                frontier.append(key)
    return graph, local, blocked, frontier


def self_test() -> None:
    from dataclasses import replace
    from tempfile import TemporaryDirectory

    def expect(condition: bool) -> None:
        if not condition:
            raise RuntimeError("ledger self-test failed")

    with TemporaryDirectory() as work:
        root = Path(work)
        path = root / "packet"
        path.write_bytes(b"fixture")
        packet = "packet#" + hashlib.sha256(path.read_bytes()).hexdigest()
        leaf = Claim("unit", "IP", "v1", "reviewed", "covered", "-", packet, "response")
        parent = replace(leaf, claim="soc", needs="unit@v1", guarantee="composition")

        def test(child: Claim):
            return audit({"unit": child, "soc": parent}, root, "soc")

        expect(not test(leaf)[2])
        for changes in ({"status": "reported"}, {"status": "granted"}, {"status": "bounded"},
                        {"cover": "missing"}, {"cover": "unreachable"}):
            _, _, blocked, frontier = test(replace(leaf, **changes))
            expect(blocked == {"unit", "soc"} and frontier == ["unit"])
        for changes, reason in (({"scope": "v2"}, "expects"), ({"needs": "soc@v1"}, "circular"),
                                ({"needs": "lost@v1"}, "absent"), ({"evidence": "-"}, "sha256")):
            try:
                test(replace(leaf, **changes))
            except ValueError as exc:
                expect(reason in str(exc))
            else:
                raise RuntimeError(f"accepted invalid {changes}")
        path.write_bytes(b"altered")
        expect(test(leaf)[2] == {"unit", "soc"})
        path.unlink()
        expect(test(leaf)[2] == {"unit", "soc"})
    print("PASS  reviewed chain, report-only, grant, bound, covers, mismatch, cycle, missing provider, evidence integrity")


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--ledger", type=Path, default=Path(__file__).with_name("soc_contracts.tsv"))
    p.add_argument("--goal", help="show only this claim and its prerequisites")
    p.add_argument("--card", action="store_true", help="show immediate dependencies of --goal")
    p.add_argument("--strict", action="store_true", help="exit 1 for any blocked claim in scope")
    p.add_argument("--self-test", action="store_true")
    args = p.parse_args()
    if args.self_test:
        self_test()
        return 0
    if args.card and not args.goal:
        p.error("--card requires --goal")
    try:
        claims = read(args.ledger)
        graph, local, blocked, frontier = audit(claims, args.ledger.parent, args.goal)
    except (csv.Error, OSError, ValueError) as exc:
        p.error(str(exc))
    print(f"{args.goal or 'ALL'} | {len(local)} claims | {len(blocked)} blocked | "
          f"{len(frontier)} ready for evidence work")
    keys = [args.goal, *graph[args.goal]] if args.card else list(local)
    for key in keys:
        row = claims[key]
        parents = [d for d in graph[key] if d in blocked]
        print(f"  {key}@{row.scope} [{row.owner}] {local[key] or 'reviewed'}"
              + (f" | waiting on {', '.join(parents)}" if parents else ""))
        if args.card:
            print(f"    {row.guarantee}\n    cover={row.cover}  evidence={row.evidence}")
    if not args.card:
        print("  Next evidence work | " + (", ".join(frontier) or "none"))
    print("  BLOCKED" if blocked else "  Evidence ready for integration review. No proof inferred.")
    return int(args.strict and bool(blocked))


if __name__ == "__main__":
    raise SystemExit(main())
