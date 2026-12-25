# A fixed-request oracle for the first off-line neighbour

**The uncut circuit reached an associated result at age 2668, and the checked real word passed the interval and error tests.** Four variants forced the same sampled result and matched every one of 2,289 product events. The uncut run finished first among the four. The free-product model admits a counterexample. No JasperGold command ran here.

This new lab uses Yosys, its Slang front end and [an independent Python interpreter of a BTOR2 subset](btor.py). It asks whether the initial unknowns matter to *this one transaction*. It does not estimate a general SAT solve time. The pilot directory and the original Zeta checkout supply the matching input files.

See [the numerical CEX log](COUNTEREXAMPLES.md) for the 512-bit follow-up, and [the symbolic sieve](../SIEVE.md) for finding another distinct pair.

## Measured results

The fixed input is Z64, Q16.16 raw sigma `0x00008001`, raw t `0x000e227d`, N=42 and M=2. The deadline corresponds to age 2668 measured from the first accepted request at age zero. [Recorded results](results.json) include the tool versions, file hashes, timings, checks, words and an independent 256-bit Arb re-evaluation.

| Model | Cuts | Live BTOR operations | Cold wall seconds | Interpretation seconds | Largest process MiB | Finding |
|---|---:|---:|---:|---:|---:|---|
| real | 0 | 9,207 | 7.670 | 4.236 | 542.8 | Certificate forced |
| mant | 2 | 9,021 | 13.432 | 8.151 | 541.3 | Same result and checked guards |
| mant_cexp | 9 | 6,928 | 11.340 | 6.647 | 540.6 | Same result and checked guards |
| guarded | 14 | 5,166 | 8.713 | 4.076 | 501.8 | Same result and checked guards |
| free_zero | 14 | 5,166 | 6.379 | 2.000 | 509.4 | One choice falsifies deadline |
| windows_lower | 3 | 8,004 | 12.837 | 7.761 | 490.6 | One lower-endpoint policy passes |
| windows_upper | 3 | 8,004 | 13.264 | 7.534 | 457.0 | One upper-endpoint policy passes |

Each mode had a fresh worker and cold elaboration, run serially with **3,600 seconds maximum per mode**. Wall time includes Python startup and source preflight. The optional independent Arb computation is separate. Largest process is the maximum reported RSS high-water mark across the worker and its children, measured individually. It excludes aggregate job memory. Each measurement is a single local trial. The guarded variant removed about 44% of the live word operations but required an extra evaluation before each state transition. The modest difference in interpretation time alone is insufficient to predict any farm speedup.

## Reproduce

From the inner `zeta-formal/zeta/` checkout use the commands below. The run used the same design, generated SV, operands and ROM hashes as the committed pilot.

```sh
python3 -B zeta-mul-pilot/oracle/test_btor.py
python3 -B zeta-mul-pilot/oracle/oracle.py --pilot zeta-mul-pilot --mode real --timeout 3600
python3 -B zeta-mul-pilot/oracle/oracle.py --pilot zeta-mul-pilot --mode guarded --timeout 3600
```

With a Zeta Python environment containing python-flint, run all seven modes and the independent analytic comparison. Choose a new output file on each run.

```sh
.venv/bin/python -B zeta-mul-pilot/oracle/oracle.py --pilot zeta-mul-pilot --mode all --timeout 3600 --arb --out /tmp/first-oracle.json
```

The Python driver uses POSIX process groups for its worker deadline. It requires Yosys with Slang and BTOR2 support on PATH. The optional Arb comparison requires python-flint. If table files are missing, use the repository environment to run `python3 formal/euler_maclaurin/gen_tables.py` followed by `python3 formal/em_compositional/rom_bind.py` once. The pilot source preflight requires exact design and ROM identity. Use the same Z64 tables and pilot generator as the recorded study. No simulation trace or untrusted checkpoint is loaded into the circuit.

The driver reports `holds` or `fails` for the specified mode's sampled assertion at the deadline. The exit code indicates whether the selected checks completed with definite outcomes. The deliberate `free_zero` failure therefore exits successfully. A timeout or unresolved evaluation produces a nonzero exit code. The program treats an unknown guard or required observation as an open check.

## Why this oracle can help

1. **Keep the real circuit.** [The driver](oracle.py) regenerates the top from the checked pilot header and uses the repository's `state_regs.py` sources and same-cycle SVA rewrite. It exports observations of age, launch, output, certificate, counters, product operands, product bits and consumer enables. The Yosys flow removes formal cells, including all assumptions, and checks the monitored values explicitly at the sampled ages. No SAT unrolling is needed. The native `$readmemh` path replaces the Jasper-specific bound ROM front end. Every instantiated ROM row, 20,347 including two instances of the exponential table, must match the source images.
2. **Preserve uncertainty.** Each bit is 0, 1 or unknown. Unknown means both Boolean choices. All 7,419 scalar flip-flop bits in the real model and writable arrays start arbitrary. One rising edge has reset asserted, followed by uninterrupted normal clocks. After reset 7,335 scalar flip-flop bits are still unknown. Initial ROM writes and synchronous updates are explicit. Unknown arithmetic may return a fully unknown word, and unknown selectors merge alternatives conservatively. The checker never fills a missing bit from a trace. If a necessary value remains unknown, the check stops. The [small independent regression](test_btor.py) passed 127,296 concrete containment checks across 27 operations. The interpreter, synthesis and BTOR export remain trusted software.
3. **Check the oracle against the producer.** In `real`, the multiplication table supplies no RTL inputs. Its schedule, every actual operand pair, each recomputed integer product modulo the target width, and both four-cycle valid pipelines are checked against the observed uncut netlist. The transcript hash agrees across all four exact variants.
4. **Avoid assuming the operands.** For a cut, the driver checks every selected bit against its RTL alias and removes exactly one complete producer in the Yosys JSON, a multiply or a registered mantissa result. It checks that the replacement input now drives the observation. At each age, a first evaluation leaves all these products unconstrained. Only if the actual consumption condition, operands and timing are already forced to match will the second evaluation use the oracle's integer product. Unlisted products stay free. Only the second evaluation advances state. Thus a replacement cannot manufacture its own matching guard.
5. **Check the same deadline.** Every exact variant checks that only age 0 accepts and only age 2668 responds in the interval. A result must be associated with that request, with 44 entry beats and two Bernoulli beats, no overflow or underflow, positive normalized finite real output in the pilot window and magnitude above the stated error. Under the two-state BTOR semantics and conservative abstract transfer rules, the known observations apply to every represented unreset initial state for this transaction. This is a fixed-instance, bounded argument with a custom checker. It supplies no independent proof certificate for a SAT solver or commercial engine, no theorem about the entire input box and no signoff of an arbitrary sequence of transactions.

## Adverse tests and the numerical check

**Free products.** Driving every cut product to zero after reset is a legal choice in an unconstrained product abstraction. It produced both packed zeros at age 2281 and no result at age 2668. This falsifies the deadline in the free model. The same words are infeasible for the checked exact circuit.

**Range guards.** The two window experiments constrain the three 120 × 120 Horner products. They choose the lower or upper possible magnitude under the 32-bit slice rule at every use. The sign follows the operands. Both experiments checked all 1,783 relevant uses, including 1,720 products differing from exact arithmetic, with zero range misses. Both returned in-window real words that differ from the uncut result. These are two deterministic examples. A proof for all possible mixtures of the allowed values still requires an independent universal argument. Neither experiment predicts that the Jasper `windows` proof will close.

**Real output.** The exact variants produced `0ffff0d3ce9215cf34656c` and `1fffee9560c82c703b49cc`. Arb computed Re ζ ≈ 1.2612123673218319 × 10⁻⁵. The decoded real RTL output was ≈ 1.2624676023909108 × 10⁻⁵. Their absolute difference was ≈ 1.2552350690788582 × 10⁻⁸, below the supplied limit ≈ 3.1530309183045798 × 10⁻⁶. Arb also checked both extremes of the supplied real window against that limit. The limit concerns this real component for this input. No imaginary error claim was needed.

## Comparison to run on the farm

Use the original pilot's `mul_open real` then `mul_prove first 3600s`. Save the run. Repeat with `mul_open guarded` and the identical target and budget. Compare elapsed time, memory, first active deadline, proof verdict and cost to discharge the concrete guards. Check the original monitor and product obligations separately before treating a conditional result as closed. A second useful test is `windows` with adversarial choices made independently at every consumption. This is exactly the quantifier the two endpoint strategies leave open.
