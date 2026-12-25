#!/usr/bin/env python3
"""Check lifted and original epsilon decisions with live Arb and a native header."""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TRIAGE = Path(__file__).with_name("triage.py")
HEADER = (
    "# settings: eps_exp=-15 eps1_exp=-16 symmetry=1 em_m=50 radius=0 "
    "sigma=0x00000001..0x0000ffff t=0x000e227c..0x000e227d rom=abc "
    "assume_mul=1 reset_zero=0 xi_column=1 claim_eps_exp=-16"
)


class Triage(unittest.TestCase):
    def review(self, header, *options, reject=False):
        with tempfile.TemporaryDirectory() as work:
            src, dst = Path(work) / "points.tsv", Path(work) / "review.json"
            src.write_text(header + "\n0x8001 0xe227c\n0x8001 0xe227d\n")
            run = subprocess.run(
                [sys.executable, "-B", TRIAGE, src, "--out", dst, *options],
                text=True, capture_output=True,
            )
            if reject:
                self.assertEqual(run.returncode, 2, run.stderr)
                self.assertFalse(dst.exists())
                return
            self.assertEqual(run.returncode, 0, run.stderr)
            self.assertTrue(run.stdout.endswith("2 unique points, 0 unresolved zero candidates\n"))
            return json.loads(dst.read_text())

    def test_xi_lift(self):
        result = self.review(HEADER)
        self.assertEqual((result["eps_exp"], result["claim_eps_exp"]), (-15, -16))
        lifted_only, both = result["records"]
        self.assertEqual(lifted_only["mathematical_strict_proxy"], "counterexample")
        self.assertEqual(lifted_only["mathematical_claim_proxy"], "holds_at_point")
        self.assertEqual(both["mathematical_claim_proxy"], "counterexample")

    def test_ordinary_threshold(self):
        for header in ("", "# settings: eps_exp=-16 eps1_exp=-16 radius=0"):
            result = self.review(header)
            self.assertNotIn("claim_eps_exp", result)
            self.assertEqual(result["records"][0]["mathematical_strict_proxy"], "holds_at_point")

    def test_contradictions(self):
        self.review(HEADER, "--eps-exp", "-16", reject=True)
        for header in (
            HEADER.replace("xi_column=1", "xi_column=0"),
            HEADER.replace(" claim_eps_exp=-16", ""),
            HEADER.replace("000e227d", "7fffffff"),
            HEADER + " claim_eps_exp=-17",
            HEADER.replace("radius=0", "radius=1"),
        ):
            with self.subTest(header=header):
                self.review(header, reject=True)


if __name__ == "__main__":
    unittest.main()
