#!/usr/bin/env python3
"""Read raw point pairs (including a Zeta .cex.tsv) without modifying the list."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import sys

import flint
from flint import acb, arb, ctx

PAIR = re.compile(r"0x([0-9a-fA-F]{1,8})\s+0x([0-9a-fA-F]{1,8})")


def parse(raw):
    seen = set()
    for line_no, line in enumerate(raw.decode("utf-8").splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        match = PAIR.fullmatch(line)
        if not match:
            raise ValueError(f"line {line_no}: expected two raw hexadecimal words")
        pair = tuple(int(word, 16) for word in match.groups())
        if not 0 < pair[0] < 65536 or not 0 <= pair[1] < 2**31:
            raise ValueError(f"line {line_no}: outside the legal Q16.16 domain")
        if pair not in seen:
            seen.add(pair)
            yield pair


def strict_proxy(mag, delta, eps, sigma_eps):
    if delta < sigma_eps or mag >= eps:
        return "holds_at_point"
    if mag < eps and delta >= sigma_eps:
        return "counterexample"
    return "undecided"


def classify(sigma, height, eps_exp, sigma_exp, precision, claim_eps_exp=None):
    ctx.prec = precision
    # Integers divided by powers of two, with no floating-point conversion.
    x = arb(sigma) / 65536
    y = arb(height) / 65536
    eps = arb(2)**eps_exp
    sigma_eps = arb(2)**sigma_exp
    z = acb(x, y).zeta()
    mag = abs(z)
    delta = abs(x - arb(1)/2)
    if not z.is_finite() or not mag.is_finite():
        raise ValueError("nonfinite enclosure")
    nonzero = bool(mag > 0)
    row = dict(sigma_raw=f"0x{sigma:08x}", t_raw=f"0x{height:08x}",
               exact_zero_candidate="discard_nonzero" if nonzero else "retain_unresolved",
               mathematical_strict_proxy=strict_proxy(mag, delta, eps, sigma_eps),
               precision_bits=precision, zeta_re=z.real.str(55), zeta_im=z.imag.str(55),
               magnitude=mag.str(55), margin_above_zero=mag.lower().str(55),
               epsilon_minus_magnitude=(eps-mag).str(55), sigma_distance=delta.str(25))
    # Both comparisons use the same analytic enclosure at this point only.
    if claim_eps_exp is not None:
        claim_eps = arb(2)**claim_eps_exp
        row["mathematical_claim_proxy"] = strict_proxy(mag, delta, claim_eps, sigma_eps)
        row["claim_epsilon_minus_magnitude"] = (claim_eps-mag).str(55)
    return row


def undecided(row):
    return (row["mathematical_strict_proxy"] == "undecided" or
            row.get("mathematical_claim_proxy") == "undecided")


def read_settings(parser, header, args):
    fields = {}
    for token in header.removeprefix("# settings:").split():
        key, sep, value = token.partition("=")
        if not sep or not value or key in fields:
            parser.error(f"malformed or duplicate CEX setting {token}")
        fields[key] = value
    for field, attr in (("eps_exp", "eps_exp"), ("eps1_exp", "sigma_exp")):
        value = fields.get(field, "")
        if not re.fullmatch(r"-?\d+", value) or getattr(args, attr) not in (None, int(value)):
            parser.error(f"missing or contradictory {field} in settings")
        setattr(args, attr, int(value))
    if not re.fullmatch(r"0+", fields.get("radius", "")):
        parser.error("point checks cannot validate a nonzero or unspecified skip radius")
    xi = fields.get("xi_column", "0")
    if xi not in ("0", "1") or (xi == "1") != ("claim_eps_exp" in fields):
        parser.error("claim_eps_exp must be present exactly when xi_column=1")
    if xi == "0":
        return None
    if not re.fullmatch(r"-?\d+", fields["claim_eps_exp"]):
        parser.error("invalid claim_eps_exp")
    claim = int(fields["claim_eps_exp"])
    # Minimum lift from the native launcher for the whole window.
    lift = 1
    if "t" in fields:
        window = re.fullmatch(r"0x([\da-fA-F]{1,8})\.\.0x([\da-fA-F]{1,8})", fields["t"])
        if not window or not 0 <= int(window[1], 16) <= int(window[2], 16) < 2**31:
            parser.error("invalid xi height window")
        lift += sum(int(window[2], 16) > bound for bound in (96 << 16, 1536 << 16, 24576 << 16))
    if args.eps_exp < claim + lift:
        parser.error(f"xi_column=1 requires eps_exp >= claim_eps_exp + {lift}")
    return claim


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--bits", type=int, default=512)
    parser.add_argument("--eps-exp", type=int, help="Jasper exponent, e.g. -16 gives 2^-16")
    parser.add_argument("--sigma-exp", type=int, help="Jasper exponent, e.g. -16 gives 2^-16")
    args = parser.parse_args()
    if args.bits < 128:
        parser.error("use at least 128 bits")
    raw = args.input.read_bytes()
    settings = [line.strip() for line in raw.decode("utf-8").splitlines()
                if line.strip().startswith("# settings:")]
    if len(settings) > 1:
        parser.error("ambiguous CEX settings")
    claim = read_settings(parser, settings[0], args) if settings else None
    if args.eps_exp is None:
        args.eps_exp = -16
    if args.sigma_exp is None:
        args.sigma_exp = -16
    if claim is not None:
        print(f"Analytic point checks at run 2^{args.eps_exp} and claim 2^{claim}. "
              "RTL and omitted columns remain unchecked.")
    rows = []
    for x, y in parse(raw):
        for precision in (args.bits, args.bits*2, args.bits*4):
            row = classify(x, y, args.eps_exp, args.sigma_exp, precision, claim)
            if row["exact_zero_candidate"] == "discard_nonzero" and not undecided(row):
                break
        rows.append(row)
        status = row["mathematical_strict_proxy"]
        if claim is not None:
            status = f"run={status} claim={row['mathematical_claim_proxy']}"
        print(row["sigma_raw"], row["t_raw"], row["exact_zero_candidate"], status)
    if not rows:
        parser.error("empty candidate list")
    pending = sum(r["exact_zero_candidate"] != "discard_nonzero" for r in rows)
    result = dict(input=args.input.name, sha256=hashlib.sha256(raw).hexdigest(),
                  python_flint=flint.__version__, eps_exp=args.eps_exp, sigma_exp=args.sigma_exp,
                  count=len(rows), unresolved_zero_candidates=pending, records=rows)
    if claim is not None:
        result.update(xi_column=1, claim_eps_exp=claim)
    if args.out:
        with args.out.open("x") as f:
            json.dump(result, f, indent=2)
            f.write("\n")
    else:
        print(json.dumps(result, indent=2))
    print(len(rows), "unique points,", pending, "unresolved zero candidates")
    return int(bool(pending) or any(undecided(r) for r in rows))


if __name__ == "__main__":
    sys.exit(main())
