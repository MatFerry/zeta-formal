# 06 · One Jasper GUI session

**Start in the inner `zeta-formal/zeta/` directory.** The pilot is checked in under `zeta/zeta-mul-pilot/`. Its inputs were captured at [revision 0fc13b0c](https://github.com/MatFerry/zeta-formal/tree/0fc13b0c7e03db30d0e5f5f7187a7a39f4f73f6f/zeta). The example uses the released generic-simulation multiplier tiles and checked ROM bindings. The pilot has separate files and does not change repository RTL. No Jasper command was executed as part of this investigation.

## Installation from tcsh

Prepare the Zeta ROMs in a fresh checkout if absent. Table generation uses the repository Python environment including mpmath. An already prepared checkout only needs the verification commands.

```tcsh
cd zeta-formal/zeta
ls formal/em_compositional/jg.f
python3 formal/euler_maclaurin/gen_tables.py
python3 formal/em_compositional/rom_bind.py
python3 -B zeta-mul-pilot/source_id.py --check
python3 -B zeta-mul-pilot/build_pilot.py --check
jg
```

The minimum GUI files in `zeta-mul-pilot/` are `run_mul_pilot.tcl`, `mul_pilot.sv`, `mul_prefix.sv`, `operands.tsv`, `build_pilot.py`, `source_id.py` and `evidence/source.sha256`. The ROMs and the DUT still come from Zeta. The source manifest includes every file in `jg.f`, the E2E harness, ROM scripts, generated ROM binding and five ROM inputs. A difference needs review before using the constants. The driver requires Python 3.9+ and the repository ROM checks.

## First comparison from the Jasper GUI

**Save prior GUI work. Each successful `mul_open` preflight is followed by `clear -all`.** Sourcing the pilot defines commands. It launches nothing by itself. Use a single GUI session. To apply an existing site ProofGrid setup set `::env(ZETA_PROOFGRID_TCL)` to its path before opening the design. Omit the hook if unnecessary. The setup should only configure resources and engines. Save the farm logs and site settings alongside the results.

Run these Tcl lines in order. Wait for the first proof to finish and save any interactive traces before opening guarded. Both use the same fixed input and target. Record the native verdict, elapsed time, memory and slot usage for each. Do not warm up either database with another proof.

```tcl
source zeta-mul-pilot/run_mul_pilot.tcl
mul_open real
mul_prove first 3600s
mul_open guarded
mul_prove first 3600s
```

## After the comparison

The guarded model is still loaded. For functional diagnostics run the following separately.

```tcl
mul_prove deadline 300s
mul_prove timing 300s
mul_prove monitors 900s
mul_prove protocol 900s
mul_prove certificate 900s
```

Run one line at a time and inspect the results. `deadline` is one possible associated output. `timing` checks the launch and response schedule. `first` is the first-response numerical assertion. A failure at this stage needs the first diverging product and its guard. If the cover is unreachable, resolve reset, assumptions, ROM loading and consistency before interpreting any proof. If undetermined, preserve the uncertainty.

| Command after `mul_open` | Targets |
|---|---|
| `mul_prove deadline 300s` | One result cover at age 2668 |
| `mul_prove timing 300s` | One assertion of acceptance at age 0 and output exactly at age 2668 through the deadline |
| `mul_prove first 900s` | One associated, finite, positive, in-window real result above the error bound with flags clear |
| `mul_prove monitors 900s` | 14 usage and operand assertions, 2 delayed-valid assertions and 14 product-use covers |
| `mul_prove protocol 900s` | Table sentinels, request matching, ROM range, flags and normalization, seven assertions |
| `mul_prove enclosure 900s` | The original `ap_offline_rtl_enclosure` alone |
| `mul_prove certificate 900s` | Original legality, uniqueness, completion, enclosure, exclusion and result cover |
| `mul_prove products 900s` | All 14 guarded implications as concrete assertions in `real` only |
| `mul_prove windows 900s` | Three range-fit assertions plus three use covers in `windows` or `real` |
| `mul_prove bounds 900s` | Three range implications as assertions in `real` only |

## Compare separately from the functional sequence

Running multiple commands on the same loaded model can reuse work. For a cost comparison, save results and reopen each model before proving **one** common target. Record the solver's actual time and resource limits.

```tcl
mul_open real
mul_prove first 300s
mul_open mant
mul_prove first 300s
mul_open mant_cexp
mul_prove first 300s
mul_open guarded
mul_prove first 300s
mul_open windows
mul_prove first 300s
```

| Mode | Cut nets | Assumptions added to the existing input constraints |
|---|---:|---|
| `real` | 0 | None. The reference design also exposes the concrete product assertions. |
| `mant` | 2 | Two delayed mantissa product guards |
| `mant_cexp` | 9 | Mantissa plus seven complex-exponential product guards |
| `guarded` | 14 | All lookup guards including exponential, phase and scaling |
| `windows` | 3 | Bounds on the three signed 120 × 120 Horner products. All other multipliers stay concrete. |
| `free` | 14 | None. Use `mul_prove timing 300s` as a diagnostic. Spurious traces are possible. |

The `windows` variant is a separate branch relative to `real`. Exact operand hit checks can fail by design under loose range constraints. Use `mul_prove windows 900s` and inspect the range guards. For concrete discharge use a fresh `mul_open real` followed by `mul_prove products 900s`, `mul_prove monitors 900s`, `mul_prove bounds 900s` and `mul_prove windows 900s`. If a grouped check runs out of resources, split by producer. Verify the exact property names in `get_property_list` before running single targets.

## Monitor and interpret

The driver prints its output directory under `sim_build/zeta_compositional/mul-<mode>-...`. It records source identity, ROM checks, cuts, event timestamps and six-column property snapshots. `mul_save manual` saves another snapshot when the GUI accepts commands. The native CSV is best effort. A missing field is marked `?`. Use the full native report to check verdicts, bounds, unreachable preconditions and assumptions. A successful Tcl return code says the command returned.

From a shell, point [mul_status.py](../mul_status.py) at the resulting TSV and native log. Use [worker_watch.py](../worker_watch.py) on an individual Linux worker when appropriate. See the monitoring report for examples. Neither tool starts or cancels remote work.

The [Tcl regression](../test_driver.tcl) ran under plain tclsh against mocked Jasper commands with real ROM verification. It checked the six modes, target counts, failed preflights and report handling. Vendor command behavior, internal visibility after elaboration, actual cone removal, engine memory and proof results remain untested. If the target count differs, examine `get_property_list` and the elaborated hierarchy before continuing.
