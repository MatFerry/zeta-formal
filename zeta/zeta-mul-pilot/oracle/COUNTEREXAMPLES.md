# Candidate log and continuation

**CEX-001, first off-line neighbor, discarded from the exact-zero queue.** Keep it as a regression for the strict threshold assertion and for the abstraction. The fixed point is Z64, N=42, M=2, raw Q16.16 sigma `0x00008001`, t `0x000E227D`. The inputs are exactly 0.5000152587890625 and 14.1347198486328125.

| Question | Evidence | Disposition |
|---|---|---|
| Can an unconstrained product model fail? | In the [free_zero run](results.json) all 14 cut products are set to zero. An associated response at age 2281 has both packed words equal to `0x2000000000000000000000`, the MPF zero encoding. There is no certified output at age 2668. | A real counterexample to the freely cut model. Keep the trace recipe. The selected products violate the concrete arithmetic. |
| Does the concrete RTL do that? | The uncut oracle and guarded run both produce `0x0ffff0d3ce9215cf34656c` and `0x1fffee9560c82c703b49cc` at age 2668. The decoded magnitude is about 1.28194034303817 × 10⁻⁵. | The free trace is spurious with respect to the concrete fixed request. Retain the guards. |
| Is the exact mathematical value zero? | 512-bit Arb bounds Re ζ near 1.261212367321832 × 10⁻⁵ and Im ζ near −2.243273750271331 × 10⁻⁶. The magnitude enclosure excludes zero. | Discard this point from the exact-zero search. No other input is excluded by this check. |
| Does the old proximity implication hold? | Both the concrete decoded magnitude and the analytic magnitude are below ε = 2⁻¹⁶. The sigma distance is **exactly** 2⁻¹⁶. The strict consequent fails. | Keep the counterexample to `ap_small_implies_near_half` under equal tolerances. Increased precision confirms it. |
| What did the inverted BTORMC run show? | With `certified` deliberately negated, the guarded checker reached the bad state at frame 2669. | A positive non-vacuity test of the original obligation. No additional candidate was discovered. |

## Continuing through the repository's point suite

The three other first-zero neighbors are analytical checks, not newly reported Jasper traces. The [first four records](first-neighbors.json) and [remaining 110 records](remaining.json) cover exactly sigma raw `0x7fff` and `0x8001` at each of the 57 distinct heights in `formal/em_compositional/gen_jobs.py::ZERO_POINTS`. Every argument was constructed as an exact integer divided by 65536. All calculations completed at 512-bit precision with python-flint 0.9.0. Arb performed interval comparisons before rendering decimal values.

| Sigma raw | Height raw | Analytic magnitude, approximate | Exact zero | Strict equal-tolerance proxy |
|---|---|---:|---|---|
| 0x8001 | 0xe227d | 1.28100718447326 × 10⁻⁵ | Excluded | Fails |
| 0x7fff | 0xe227d | 1.28102302805092 × 10⁻⁵ | Excluded | Fails |
| 0x8001 | 0xe227e | 1.44551612275132 × 10⁻⁵ | Excluded | Fails |
| 0x7fff | 0xe227e | 1.44553400100974 × 10⁻⁵ | Excluded | Fails |
| Remaining 110 | 55 other heights | All ≥ 2⁻¹⁶ | All excluded | Holds at these points |

**114 excluded, zero unresolved exact-zero candidates, four strict-proxy counterexamples.** This is a finite analytical point set. No cell, neighboring rectangle, untested input or continuous interval follows. No new RTL checks are claimed on the other 113 points.

## Apply to later Jasper counterexamples

Run from the inner `zeta/` using a Python environment with python-flint. The script reads the signed threshold exponents from the Jasper settings header and rejects mismatches or a nonzero exclusion radius. Headerless lists default to −16 for both thresholds. The parser accepts raw two-column point files including comment lines from a Jasper `.cex.tsv`. It reads and hashes the original file, preserves it and writes a new JSON decision log. A result containing zero is retained for review, never classified as an exact zero. Unresolved comparisons retry at twice and four times the starting precision.

For a ξ-column list, `mathematical_strict_proxy` tests the raised exponent and `mathematical_claim_proxy` tests the original claim. Both use the same Arb enclosure of exact ζ. For example, at `0x8001/0xe227c` the mathematical magnitude lies between 2⁻¹⁶ and 2⁻¹⁵. This violates the raised test and satisfies the original implication. The two analytic decisions give no verdict about omitted RTL requests.

```tcsh
.venv/bin/python -B zeta-mul-pilot/oracle/triage.py zeta-mul-pilot/oracle/first-neighbors.tsv --bits 512 --out /tmp/first-reviewed.json
.venv/bin/python -B zeta-mul-pilot/oracle/triage.py zeta-mul-pilot/oracle/remaining.tsv --bits 512 --out /tmp/remaining-reviewed.json
.venv/bin/python -B zeta-mul-pilot/oracle/triage.py /path/to/job.cex.tsv --out /tmp/job-reviewed.json
```

The existing [Jasper search loop](../../formal/em_compositional/README.md#listing-the-counterexamples) owns its settings, exclusions and continuation. A point-only check supports skipping that exact pair in an exact-zero search. Use radius zero for this interpretation. Do not copy the analytical queue over a Jasper file, remove the CEX from the original property verdict or assert a stronger property on an excluded point. Excluding the sole request in this fixed pilot would make the experiment vacuous. Continue on the next point or window instead.
