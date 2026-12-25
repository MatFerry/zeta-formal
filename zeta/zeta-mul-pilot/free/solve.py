#!/usr/bin/env python3
"""Check the first result from reset with BTORMC, with wall and RSS limits."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time

# k=0 is reset and k=1 is age 0. No extra sampled check register.
DEADLINE = 2669


def memory(pid):
    # BTORMC is a single process. This monitors only our own direct child.
    sample = subprocess.run(["ps", "-o", "rss=,vsz=", "-p", str(pid)],
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if sample.returncode == 1 and not sample.stdout.strip() and not sample.stderr:
        return None
    if sample.returncode or len(sample.stdout.split()) != 2 or not all(v.isdigit() for v in sample.stdout.split()):
        raise RuntimeError(f"Unable to sample child RSS: {sample.stderr}")
    return tuple(int(v)/1024 for v in sample.stdout.split())


def classify(log, code, why, bound):
    completed = set()
    witness = None
    with log.open(errors="replace") as f:
        for line in f:
            m = re.search(r"bad state property 0 (?:reachable )?at bound k = (\d+) (UNSATISFIABLE|SATISFIABLE)\b",line)
            if m:
                if m[2] == "SATISFIABLE":
                    witness = int(m[1])
                else:
                    completed.add(int(m[1]))
    verdict = why or "incomplete"
    if not why and witness is not None:
        verdict = "counterexample"
    elif not why and code == 0 and completed == set(range(bound+1)):
        verdict = "deadline_pass" if bound >= DEADLINE else "prefix_only"
    return verdict, completed, witness


def run(folder, timeout, cap, bound, growth):
    model = folder/"model.btor"
    digest = hashlib.sha256(model.read_bytes()).hexdigest()
    cmd = ["btormc", "-v", "-kmax", str(bound), "--trace-gen=0", "model.btor"]
    log = folder/"solver.log"
    if cap or growth:
        memory(os.getpid())
    start_vsz = None
    why = None
    with log.open("x") as f:
        start = time.monotonic()
        child = subprocess.Popen(cmd, cwd=folder, stdout=f, stderr=subprocess.STDOUT)
        try:
            while True:
                pid, code, info = os.wait4(child.pid, os.WNOHANG)
                if pid:
                    child.returncode = os.waitstatus_to_exitcode(code)
                    break
                if time.monotonic()-start >= timeout:
                    why = "timeout"
                elif cap or growth:
                    sample = memory(child.pid)
                    if sample:
                        rss, vsz = sample
                        if start_vsz is None and time.monotonic()-start >= 0.25:
                            start_vsz = vsz
                        if cap and rss >= cap:
                            why = "rss_guard"
                        elif growth and start_vsz and vsz - start_vsz >= growth:
                            why = "vm_growth_guard"
                if why:
                    child.kill()
                    _, code, info = os.wait4(child.pid, 0)
                    child.returncode = os.waitstatus_to_exitcode(code)
                    break
                time.sleep(.25)
        finally:
            if child.returncode is None:
                child.kill()
                child.wait()
    seconds = time.monotonic()-start
    peak = info.ru_maxrss / (1024**2 if sys.platform == "darwin" else 1024)
    verdict, completed, witness = classify(log, child.returncode, why, bound)
    result = dict(command=cmd, model_sha256=digest, elapsed_s=round(seconds,3),
                  cpu_s=round(info.ru_utime+info.ru_stime,3), peak_mib=round(peak,2),
                  timeout_s=timeout, sampled_rss_stop_mib=cap, vm_growth_stop_mib=growth,
                  returncode=child.returncode,
                  verdict=verdict, last_unsat=max(completed,default=None),
                  checked=len(completed), witness=witness)
    (folder/"result.json").write_text(json.dumps(result, indent=2)+"\n")
    print(json.dumps(result), flush=True)
    if verdict != "deadline_pass":
        if verdict == "incomplete":
            from collections import deque
            with log.open(errors="replace") as stream:
                print("".join(deque(stream, maxlen=8)), file=sys.stderr)
        sys.exit(1 if verdict == "counterexample" else 2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("work", type=Path)
    parser.add_argument("--timeout", type=int, default=3600)
    parser.add_argument("--rss-mib", type=int, default=2048, help="sampled process limit, 0 disables")
    parser.add_argument("--vm-growth-mib", type=int, default=0, help="optional VSZ growth guard after startup")
    parser.add_argument("--bound", type=int, default=DEADLINE)
    args = parser.parse_args()
    if args.timeout <= 0 or args.bound < 0 or args.rss_mib < 0 or args.vm_growth_mib < 0:
        parser.error("invalid limits")
    run(args.work.resolve(), args.timeout, args.rss_mib, args.bound, args.vm_growth_mib)


if __name__ == "__main__":
    main()
