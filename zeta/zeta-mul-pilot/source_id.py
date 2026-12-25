#!/usr/bin/env python3
"""Check exact Zeta inputs against the supplied manifest, from the inner zeta/."""
import argparse
import difflib
import hashlib
from pathlib import Path
import re
import sys

BASE = Path(__file__).resolve().parent
REFERENCE = BASE / "evidence" / "source.sha256"
LIST = "formal/em_compositional/jg.f"
BIND = "sim_build/zeta_formal/rom_bind.sv"


def manifest():
    names = {LIST, BIND, "formal/em_compositional/e2e/zeta_em_e2e.sv",
             "formal/em_compositional/rom_bind.tcl", "formal/em_compositional/rom_bind.py"}
    for line in Path(LIST).read_text().splitlines():
        item = line.partition("//")[0].strip()
        if item:
            names.add(item)
    names.update(re.findall(r"^// table (\S+) md5 ", Path(BIND).read_text(), re.M))
    return "".join(f"{hashlib.sha256(Path(p).read_bytes()).hexdigest()}  {p}\n"
                   for p in sorted(names))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="compare against worked example")
    args = parser.parse_args()
    current = manifest()
    if args.check:
        expected = REFERENCE.read_text()
        if current != expected:
            sys.stderr.writelines(difflib.unified_diff(expected.splitlines(True),
                                                      current.splitlines(True),
                                                      "pilot", "current"))
            sys.exit("Different design inputs. Review the differences and regenerate the pilot for this design.")
        print("Checked design/ROM manifest SHA256", hashlib.sha256(current.encode()).hexdigest())
    print(current, end="")


if __name__ == "__main__":
    main()
