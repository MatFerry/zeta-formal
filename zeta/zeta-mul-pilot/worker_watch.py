#!/usr/bin/env python3
"""Sample one local Linux process without sending signals. Python 3.9+."""

import argparse
import math
import os
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional, Tuple


def sample(directory: Path, fd: int) -> Tuple[int, int]:
    # Pin the original proc directory across samples. A recycled PID gets
    # a new directory. Never reopen the numeric PID to read the next sample.
    if not os.path.samestat(os.fstat(fd), directory.stat()):
        raise ValueError("PID directory changed")
    status_fd = os.open("status", os.O_RDONLY | os.O_NOFOLLOW, dir_fd=fd)
    with os.fdopen(status_fd, encoding="utf-8", errors="replace") as stream:
        fields = {}
        for line in stream:
            key, _, value = line.partition(":")
            if key in {"Pid", "VmRSS", "VmHWM"}:
                fields[key] = value.strip()
    if fields.get("Pid") != directory.name:
        raise ValueError("PID missing or changed")

    def kib(key: str) -> int:
        parts = fields.get(key, "").split()
        if len(parts) != 2 or not parts[0].isdecimal() or parts[1] != "kB":
            raise ValueError(f"{key} missing or invalid")
        return int(parts[0])

    return kib("VmRSS"), kib("VmHWM")


def describe(rss: int, peak: int, cap_gib: Optional[float]) -> str:
    text = f"rss={rss / 2**20:.3f} GiB  peak={peak / 2**20:.3f} GiB"
    if cap_gib is not None:
        ratio = rss / 2**20 / cap_gib
        text += f"  rss/cap={ratio:.1%}"
        if ratio >= 0.8:
            text += "  REVIEW (RSS >= 80% of cap)"
    return text


def self_test() -> None:
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp) / "42"
        directory.mkdir()
        status = directory / "status"
        data = "Pid:\t42\nVmRSS:\t8388608 kB\nVmHWM:\t9437184 kB\n"
        status.write_text(data)
        fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
        try:
            assert sample(directory, fd) == (8388608, 9437184)
            assert "REVIEW" in describe(*sample(directory, fd), 10)
            assert "REVIEW" not in describe(8388607, 9437184, 10)
            assert "REVIEW" not in describe(8388608, 9437184, None)
            for case in ("changed PID", "missing status", "reused PID"):
                if case == "changed PID":
                    status.write_text(data.replace("42", "41"))
                elif case == "missing status":
                    status.unlink()
                else:
                    # Keep both directories readable with matching PID fields.
                    # Only the directory identity can distinguish this reuse.
                    status.write_text(data)
                    directory.rename(Path(tmp) / "old")
                    directory.mkdir()
                    status.write_text(data)
                try:
                    sample(directory, fd)
                except (FileNotFoundError, ValueError):
                    continue
                raise AssertionError(f"accepted {case}")
        finally:
            os.close(fd)
    print("Mock status, threshold, PID change, disappearance and reuse checks passed.")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pid", nargs="?", type=int)
    parser.add_argument("--cap-gib", type=float, help="optional per-process RSS cap in GiB")
    parser.add_argument("--interval", type=int, default=300, help="seconds between samples")
    parser.add_argument("--once", action="store_true", help="print one sample and exit")
    parser.add_argument("--self-test", action="store_true", help="use only temporary fixtures")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return 0
    if args.pid is None or args.pid <= 0 or args.interval <= 0:
        parser.error("provide a positive PID and interval")
    if args.cap_gib is not None and not (0 < args.cap_gib < math.inf):
        parser.error("--cap-gib must be positive and finite")
    directory = Path("/proc") / str(args.pid)
    try:
        fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            while True:
                text = describe(*sample(directory, fd), args.cap_gib)
                print(datetime.now(timezone.utc).isoformat(), f"pid={args.pid}", text, flush=True)
                if args.once:
                    return 0
                time.sleep(args.interval)
        finally:
            os.close(fd)
    except (OSError, ValueError, OverflowError) as exc:
        print(f"Stopped monitoring PID {args.pid}: {exc}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
