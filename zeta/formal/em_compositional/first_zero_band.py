"""Check the numerical hypotheses of lean_hardy/LocalBox.lean with Arb.

Run from zeta/ with python-flint. No zero catalogue, RTL or finite difference
is involved in the band check. Optional --rtl also compares Verilator words
at the off-line points in the much smaller 17 by 17 box.
"""

from __future__ import annotations

import argparse
from fractions import Fraction

import gen_jobs
import gen_offline_certs as certs
import rh_cert_plan as certificates
import rh_path_plan as paths

T = 0xE227D
RADIUS = 8
CELLS = 128
PRECISION = 128


def check_band() -> Fraction:
    """Return a positive lower bound for Re ζ' over the entire closed band.

    Each rectangle has exact dyadic midpoint and radii. Coefficient one
    of ζ(s + X) encloses ζ'(s) for every s in that rectangle.
    """
    from flint import acb, acb_series, arb

    with certs.arb_precision(PRECISION):
        height = arb((T, -16), (RADIUS, -16))
        lower = []
        for k in range(CELLS):
            # Centre (2k+1)/256 and radius 1/256 give [k/128,(k+1)/128].
            strip = acb(arb((2 * k + 1, -8), (1, -8)), height)
            derivative = acb_series([strip, 1], prec=2).zeta()[1].real
            if not derivative > 0:
                raise ValueError(f"unresolved derivative on cell {k}: {derivative}")
            lower.append(certificates.arb_fraction(derivative.lower()))
        # Follow Mathlib's normalization Re(ζ(s) Γℝ(s)) / ‖Γℝ(s)‖ directly.
        # Cross-check the separate theta rotation used for the RTL certificates.
        for raw, sign in ((T, -1), (T + 1, 1)):
            s = acb(arb((1, -1)), arb((raw, -16)))
            gamma_r = (-s * arb.pi().log() / 2).exp() * (s / 2).gamma()
            if not abs(gamma_r) > 0:
                raise ValueError(f"gamma denominator unresolved at {raw}")
            z = (s.zeta() * gamma_r).real / abs(gamma_r)
            lo, hi = certificates.hardy_z(raw)
            if not (sign * z > 0 and min(sign * lo, sign * hi) > 0):
                raise ValueError(f"Hardy Z sign unresolved at {raw}")
    return min(lower)


def check_sweep(terms: int, error_exp: int, output: str) -> set[paths.Point]:
    """Check a local error budget and return points requiring refinement."""
    from flint import acb, arb

    box = paths.box_settings(T, 1, 1, terms)
    points = paths.box_points(box)
    _, words = paths.parse_sim(output, points)
    ambiguous = set()
    small = 0
    disagreements = []
    eps = arb((1, box["eps_exp"]))
    bound = arb((1, error_exp))
    for point in points:
        sigma, t = point
        if sigma == paths.SIGMA_HALF:
            continue
        re, im, below, ovf, unf = words[point]
        components = []
        for packed in (re, im):
            q = gen_jobs.word_value(packed)
            if q is None or ovf or unf:
                raise ValueError(f"invalid RTL output at {point}")
            components.append(arb(q.numerator) / q.denominator)
        word = acb(*components)
        z = acb(arb((sigma, -16)), arb((t, -16))).zeta()
        if not abs(z - word) < bound:
            raise ValueError(f"M={terms}: error not below 2^{error_exp} at {point}")
        if not abs(word) > bound:
            raise ValueError(f"M={terms}: cannot exclude zero at {point}")
        if below != gen_jobs.below_eps(re, im, box["eps_exp"]):
            raise ValueError(f"inconsistent RTL threshold bit at {point}")
        if not (abs(z) < eps or abs(z) >= eps):
            raise ValueError(f"Arb did not resolve the threshold at {point}")
        small += below
        if below != (abs(z) < eps):
            disagreements.append(point)
        if not (abs(word) + bound < eps or abs(word) - bound >= eps):
            ambiguous.add(point)
    if not ambiguous.issuperset(disagreements):
        raise ValueError("a definite decision was wrong")
    print(
        f"M={terms}: {small} below threshold, {len(disagreements)} different from Arb, "
        f"{len(ambiguous)} unresolved with E=2^{error_exp}"
    )
    return ambiguous


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rtl", action="store_true", help="also build three Verilator path runs")
    args = parser.parse_args()
    lower = check_band()
    print(f"Arb: Re ζ' > 0 in all {CELLS} cells (minimum lower bound ≈ {float(lower):.6g})")
    print(f"Hardy Z: negative at {T}/65536 and positive at {T + 1}/65536")
    if args.rtl:
        paths.rom_md5()
        with certs.arb_precision(160):
            for m, exponent in ((2, -25), (3, -33), (50, -61)):
                box = paths.box_settings(T, 1, 1, m)
                output = paths.run_sim(box, paths.box_points(box))
                unresolved = check_sweep(m, exponent, output)
                for sigma, t in sorted(unresolved):
                    print(f"  refine 0x{sigma:04x} 0x{t:05x}")


if __name__ == "__main__":
    main()
