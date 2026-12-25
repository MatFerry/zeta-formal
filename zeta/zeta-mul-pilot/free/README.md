# Matched free-tool comparison and farm plan

**Result.** With native ROMs, the 14-cut model checked the full deadline in 84.458 seconds. The 9-cut model also passed in 100.348 seconds. The uncut solver crossed the sampled RSS limit at the only active frame. The guarded model finished first. These are local bounded checks with a fixed input. There is no Jasper measurement yet.

## What ran

One fresh solver per model, BTORMC 3.2.4, Yosys 0.67+24 with Slang, arm64 Mac with 8 GiB. One reset edge at k=0, age zero at k=1, active assertion at k=2669. The 3,600-second limit is per solver invocation and excludes the build. No run below reached that time limit. See [measurements, model hashes and last frame messages](results.json).

| Mode | Cut products | Remaining multipliers | Build s | Solve s | Peak solver MiB | Last result |
|---|---:|---:|---:|---:|---:|---|
| real | 0 | 20 | 5.658 | 240.732 | 2,141.20 | RSS guard during k=2669. Open. |
| guarded | 14 | 0 | 6.007 | 84.458 | 1,343.05 | All 2,670 frames passed |
| guarded, inverted check | 14 | 0 | 7.280 | 77.378 | 1,351.83 | Expected SAT at k=2669 |
| mant_cexp | 9 | 5 | 5.640 | 100.348 | 1,240.23 | All 2,670 frames passed |
| mant | 2 | 12 | 6.552 | 11.735 | 1,023.77 | VSZ growth guard after k=193. Open. |

The primary pair, real and guarded, had the same sampled 2,048 MiB RSS limit. Sampling permits overshoot. The last two exploratory runs additionally stopped at 3,072 MiB of virtual address growth from startup. That guard is distinct from resident RAM. The machine was shared with other work including compilation, so single-trial wall times are approximate. There is no valid real/guarded completion-time ratio. The smaller passing variant left five products concrete while using about 103 MiB less peak solver RSS than guarded in these runs.

## What the proof checks

[build.py](build.py) checks the source hashes and generated contracts. It copies the repository's `state_regs.py` source list and native ROMs to scratch. It introduces local aliases for hierarchical ROM word references. On this single-clock target all retained temporal implications are same-cycle. The adapter checks equivalent Boolean expressions on each pre-edge frame, with one reset edge and no later reset. Other assertions and covers are removed. A static parameter assertion in `fx_mul_mod1` is excluded from the goal. The legal-point assumptions reduce to a constant true constraint. Each guarded cut adds one implication.

The model uses the same fixed raw inputs, ROM rows, N=42, M=2, positive real window, error bound, flags and request check as the Jasper pilot. The ROMs are initialized from their checked files. The Jasper driver uses bound tables. Cutpoints are introduced on the flattened nets before width reduction. Yosys checks the selected net count and the number of free drivers. The guarded build reported unused portions of the old tile pipeline during cutting. The final structural check passed. The solver verdict requires an explicit UNSAT bad-state result for every frame through the target.

A guarded result transfers only when the producer implications are justified. The [oracle](../oracle/README.md) independently checked all 2,289 uses and the identical real and guarded outputs. Its custom interpreter is an additional trust boundary. Run the uncut producer checks for commercial-tool signoff. This experiment establishes no general grid claim, continuous result, general RTL termination, or Jasper speedup.

The inverted control uses exactly the same environment but checks `age == LAST |-> !certified`. Its violation on the deadline shows that an admissible certified result exists. The first parser did not recognize BTORMC's extra word `reachable` in the SAT message. The recorded verdict was re-read from that log with the corrected parser. No Jasper CEX was produced. [The counterexample log](../oracle/COUNTEREXAMPLES.md) separates this control from the free-product failure and the original numerical threshold.

Two additional, discarded ROM-lowering experiments were stopped early because the Mac began swapping heavily. The first expanded padding into 73,663 free signals and stopped after k=112. A second split the angle constant from the data rows and stopped after k=826. The reported comparisons keep all native tables. The exploratory versions changed the obligation to include address checks and are omitted from the runner.

## Reproduce from the inner zeta/ checkout

Prepare the tables as in [the GUI instructions](../reports/06-jasper-pilot.md). Use Python 3.9+ on macOS or Linux, OSS CAD Suite with `yosys -m slang` and `btormc`, and process-local `ps` access. Choose new scratch paths for each attempt. Execute the following commands separately. An open result returns 2, a counterexample 1, and a completed deadline pass 0.

```tcsh
python3 -B zeta-mul-pilot/free/build.py real /tmp/zeta-real
python3 -B zeta-mul-pilot/free/solve.py /tmp/zeta-real --timeout 3600 --rss-mib 2048
python3 -B zeta-mul-pilot/free/build.py guarded /tmp/zeta-guarded
python3 -B zeta-mul-pilot/free/solve.py /tmp/zeta-guarded --timeout 3600 --rss-mib 2048
python3 -B zeta-mul-pilot/free/build.py guarded /tmp/zeta-inverted --negate
python3 -B zeta-mul-pilot/free/solve.py /tmp/zeta-inverted --timeout 3600 --rss-mib 2048
python3 -B zeta-mul-pilot/free/build.py mant_cexp /tmp/zeta-nine
python3 -B zeta-mul-pilot/free/solve.py /tmp/zeta-nine --timeout 3600 --rss-mib 2048 --vm-growth-mib 3072
python3 -B zeta-mul-pilot/free/build.py mant /tmp/zeta-two
python3 -B zeta-mul-pilot/free/solve.py /tmp/zeta-two --timeout 3600 --rss-mib 2048 --vm-growth-mib 3072
```

Read `build.log`, `solver.log` and `result.json` in each directory. The peak comes from the child process's high-water mark. The polling guard monitors only that process. The solver runs with full witness printing disabled. Before interpreting a failed run, check the last completed frame and the reason it stopped.

## Jasper experiments, in order

1. Compare fresh `real` and `guarded` with the same site file, machines, engine settings, seed and one-hour budget. Start from the inner `zeta/` directory. Each `mul_open` clears the design, so save existing work and any interactive traces first.
2. Run `mant_cexp` next. It removes the two mantissa and seven complex exponential products. If both guarded jobs pass, compare the cost of justifying the additional five contracts with the time they save.
3. On the winning model check `deadline`, `timing`, `monitors`, `protocol` and `certificate` separately. On `real` run `products` and `monitors`. A spurious free-product CEX has already been found. Retain the guards until each producer is checked.
4. Then run `windows` and its `windows` monitors. A universal pass under independently varying admissible products would be a stronger use of formal than replaying the two deterministic endpoint strategies. Review any failure for the first infeasible product and refine that step before generalizing.

```tcl
source zeta-mul-pilot/run_mul_pilot.tcl
mul_open real
mul_prove first 3600s
mul_open guarded
mul_prove first 3600s
mul_open mant_cexp
mul_prove first 3600s
```

The [optional sieve](../SIEVE.md) belongs to a different, symbolic search. Never exclude the sole input of the multiplier pilot.
