# Skipping one reviewed counterexample and asking for the next

Use the **original symbolic** `zeta_em_e2e.small_result.ap_small_implies_near_half` session. Save the current trace first. The fixed multiplication pilot and the offline certificate have no search space after their sole request is removed. Do not apply a skip there.

## Quick manual bypass in the existing Jasper GUI

Start from the inner `zeta/` directory. The original compositional runner defines these procedures. Select the failing property by its last name and exclude a single **accepted input pair**.

```tcl
set target [zeta_cex_target]
zeta_cex_exclude manual_001 0x00008001 0x000e227d 0
prove -property [list $target] -time_limit 3600s
```

Use a fresh name and the new witness for each subsequent point. The underlying Tcl, if the helpers are absent but this exact symbolic top is already loaded, is below. Use only one of these alternatives.

```tcl
assume -name skip_8001_e227d {!(accepted && sigma_input == 32'h00008001 && t_input == 32'h000e227d)}
prove -property {zeta_em_e2e.small_result.ap_small_implies_near_half} -time_limit 3600s
```

This excludes the combination, keeping that sigma at other heights and that height at other sigmas. A trace count alone does not impose that distinctness. Use the accepted transaction associated with the result, since the current input pins may already describe a different transaction. The exclusion affects all transactions in the current session. A later proof applies only to traces avoiding that pair and any earlier exclusions.

## Numerical review before each exclusion

If the host has Python with python-flint, load [sieve.tcl](sieve.tcl) in the current design. It checks the target and CEX status, runs Arb at 512 bits, records the decision, then calls the native exclusion with radius zero and proves only that target. An unresolved interval, failed review or abstraction CEX stops before adding an assumption. Set `::env(ZETA_PYTHON)` if python-flint lives outside `.venv/bin/python` or PATH.

The compositional runner preserves the active window, sigma tolerance, assumptions and thresholds in `::zeta_cex_context`. The sieve checks the witness against this domain and sends the settings to Arb. With the ξ reduction, the review reports both the raised test and the original claim. For an older runner without this context, set `::zeta_sieve::eps_exp` and `::zeta_sieve::sigma_exp` to the actual test exponents after sourcing. Both default to −16 in that fallback.

```tcl
source zeta-mul-pilot/sieve.tcl
sieve_next 0x00008001 0x000e227d
```

For the next confirmed violation, use `sieve_next` with no arguments if the original runner enabled `cex_witness`. Otherwise provide the next observed pair manually. The helper trusts the manually supplied pair. Look in `sim_build/zeta_compositional/sieve-review/` for each TSV input and JSON decision. These are review records. Manual exclusions last only in the current design and are not written into the native resume list.

## Existing automatic enumeration and restart

For a fresh, **separate** search use the persistent enumeration loop. This example uses the default assumptions at two heights near the first zero. Save your old session before sourcing this runner.

```tcl
set ::env(ZETA_T_LO) 32'h000e227d
set ::env(ZETA_T_HI) 32'h000e227e
set ::env(ZETA_PROVE_TIME_LIMIT) 3600s
source run_rh.tcl
```

The [default profile](../formal/em_compositional/README.md#symbolic-rh-assumptions) uses M=50, symmetry, the ξ column and exact multiplier contracts. Here only sigma words `0x8000` and `0x8001` remain. The test threshold is 2⁻¹⁵ in this window. The claim and sigma tolerance stay at 2⁻¹⁶. Only `0x8001` can fail, so two distinct exclusions leave just the on-line requests. The console and final report warn that every boundary point was excluded. A residual pass then settles neither excluded row.

The budget applies per proof call. The loop can add up to 10,000 radius-zero exclusions. It excludes first and permits offline review afterward. Sourcing again with matching settings reloads the list. To continue the old `rh_l000e227d_h000e227e` list, set `::env(ZETA_RH_ASSUMPTIONS)` to `symmetry` before sourcing.

```tcsh
.venv/bin/python -B zeta-mul-pilot/oracle/triage.py sim_build/zeta_compositional/results/rh_xi_mul_l000e227d_h000e227e.cex.tsv --out /tmp/checked-points.json
```

Never substitute a list from another property, box, ROM, threshold or M. Keep the original result, the skipped points and the residual result separate. A nonzero value can still be a valid counterexample to the strict threshold implication. [CEX-001 and the next 113 points](oracle/COUNTEREXAMPLES.md) illustrate that distinction.

The helper was tested with mock Tcl commands, the repository's actual exclusion procedure and live Arb. JasperGold has not been run here.
