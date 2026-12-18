"""Verify the request pinned by a trace_snapshot.py wrapper before elaboration.

The request was accepted before the suffix starts. Its live inputs and the
snapshot file name therefore cannot establish which point produced the state.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

from gen_jobs import host_n

PIN = re.compile(
    r"^\s*a_snap_\d+: assume property \(@\(posedge clk\) disable iff \(!snap_rst_n\)\s+"
    r"!first \|\| e2e\.([\w.]+) == (\d+)'h([\da-fA-F]+)\);$",
    re.MULTILINE,
)


def fixed_to_mpf(raw: int) -> int:
    """The harness's exact Q16.16 to Z64 conversion, including the zero flag."""
    if raw == 0:
        return 1 << 85
    bits = raw.bit_length()
    exponent = (bits - 16) & 0xFFFFF
    return (exponent << 64) | (raw << (64 - bits))


def validate_pins(text: str, sigma: int, t: int, em_m: int, mode: str) -> None:
    """Check the latched operands and the in-flight tag in generated SVA."""
    if not (0 < sigma < 65536 and 0 <= t < 2**31 and 1 <= em_m <= 50):
        raise ValueError("invalid Q16.16 point or Bernoulli count")
    n = host_n(t)
    expected = {
        "dut.sigma_q": (87, fixed_to_mpf(sigma)),
        "dut.t_mpf_q": (87, fixed_to_mpf(t)),
        "dut.t_fx_q": (64, t << 16),
        "dut.m_q": (12, em_m),
        "dut.n_q": (24, n),
        "dut.ps_q": (1, 0),
        "n_latched": (14, n),
        "pending": (1, 1),
    }
    if mode == "certificate":
        expected["offline_certificate.launched"] = (1, 1)
        expected["offline_certificate.completed"] = (1, 0)
    elif mode == "point":
        expected["one_request.launched"] = (1, 1)
        expected["sigma_latched"] = (32, sigma)
    else:
        raise ValueError(f"unknown snapshot mode {mode!r}")

    seen = set()
    for name, width, value in PIN.findall(text):
        if name not in expected:
            continue
        if name in seen:
            raise ValueError(f"duplicate snapshot pin for {name}")
        if (int(width), int(value, 16)) != expected[name]:
            raise ValueError(
                f"snapshot pin {name} disagrees with sigma=0x{sigma:08x}, t=0x{t:08x}, M={em_m}"
            )
        seen.add(name)
    missing = expected.keys() - seen
    if missing:
        raise ValueError(f"missing {mode} snapshot pins: {', '.join(sorted(missing))}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("snapshot", type=Path)
    parser.add_argument("sigma", type=int)
    parser.add_argument("t", type=int)
    parser.add_argument("em_m", type=int)
    parser.add_argument("mode", choices=("certificate", "point"))
    args = parser.parse_args()
    try:
        text = args.snapshot.read_text(encoding="ascii")
        validate_pins(text, args.sigma, args.t, args.em_m, args.mode)
    except (OSError, ValueError) as error:
        print(f"{args.snapshot}: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
