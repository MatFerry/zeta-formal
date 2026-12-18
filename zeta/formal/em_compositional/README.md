# Euler–Maclaurin compositional checks

This suite checks the RTL controller, the datapath-unit handshakes, the MPF
magnitude comparator, the original near-half assertion on selected inputs,
and opposite-direction hits on the Q16.16 grid. The
[full-domain magnitude experiment](../euler_maclaurin/README.md) releases the
inputs for the original near-half assertion.

The dataflow proof closed by induction under the unit contracts. The
first-zero neighbour also closed from the 200-cycle snapshot in `zns_200`.
The full symbolic path remains open. See [the split proof](#split-path-proof)
for the farm results and [the continuous band](#a-continuous-band-near-the-first-zero)
for an independent Lean and Arb check.

| Case | Tool | What it checks |
| --- | --- | --- |
| `ctrl` | JasperGold | Controller safety and stream counts under the datapath completion contract |
| `units` | JasperGold | Datapath completion contract under single-flight stimulus |
| `mag` | JasperGold | Equivalence of the Z64 magnitude checker and a bit-vector reference |
| `lean` | Lean 4.36.0 | Exact magnitude comparison in a finite-width model of the decoded MPF datapath |
| `e2e` | JasperGold | Packed RTL results, fixed and symbolic opposite-direction boxes, and one-request off-line error certificates |
| `dataflow` | JasperGold | `euler_maclaurin_top` calls its units with exactly the operands of `zeta_em.py` and returns its result, units black-boxed |
| `limb_mul` | JasperGold | The limb multiplier's wiring and adder tree, tiles black-boxed |
| `exp_mpf` | JasperGold | The exponential unit against its reference algorithm, products cut |
| `gram` | JasperGold | Sign change of the RTL Z(t) between two Gram points |

`units` stands for the kinds `unit_mul`, `unit_add`, and `unit_npow`. The
manifest names its cases `ctrl_proof`, `ctrl_small`, `unit_mul`, `unit_add`,
`unit_npow`, `mag_equiv`, `mag_unnormalized`, `pt_z<zero>_t<t_raw>_m<steps>`
or `_p<steps>` for a point, `win_z<zero>_t<t_raw>_w<steps>` for a window,
`box_z<zero>_t<t_raw>_s<steps>` for a fixed sign box, and `box_symbolic` for
the released sign box.
`lean` is a separate build. The Jasper suite and `summarize.py` do not
include it.

## Quick start

Put `jg` on your `PATH` using your site's JasperGold setup. In tcsh, change
to the inner `zeta/` project directory, which contains `rtl/`, `formal/`,
and `run.tcl`, and launch the GUI.

```tcsh
cd /path/to/zeta-formal/zeta
jg
```

Enter these commands in the JasperGold Tcl console. `source run.tcl`
registers the commands. Each `zeta_run` invocation starts a check.

```tcl
source run.tcl
zeta_run rtl
```

With `ZETA_KIND` unset, `zeta_run rtl` selects `dataflow_small`, which
bounds both `N` and `M` at 2 and runs directly from the checked-in sources.
Pass a kind explicitly to select a case in the console, for example
`zeta_run rtl exp_mpf`. You can also set `ZETA_KIND` and the case-specific
environment variables in tcsh before launching `jg`. The table below
lists the settings.

To run the standalone [interval-exclusion check](#finite-width-interval-exclusion),
enter the following in the same console.

```tcl
zeta_run theorem
```

### Batch alternatives

Run these commands from the same inner `zeta/` directory. The `env` prefix
sets variables for one launch and works in tcsh and sh.

Jobs that need no generated input (no Python): `ctrl`, `unit_mul`,
`unit_add`, `unit_npow`, `mag`, `dataflow`, `limb_mul`, `exp_mpf`. For
example, from tcsh or any other shell:

```sh
mkdir -p sim_build/zeta_compositional/proj
env ZETA_KIND=dataflow ZETA_JOB=dataflow_small ZETA_DF_N_BOUND=2 ZETA_DF_M_BOUND=2 jg -batch formal/em_compositional/run.tcl -proj sim_build/zeta_compositional/proj/dataflow_small
env ZETA_KIND=limb_mul ZETA_JOB=limb_mul_z192 ZETA_LIMBS=3 jg -batch formal/em_compositional/run.tcl -proj sim_build/zeta_compositional/proj/limb_mul_z192
env ZETA_KIND=exp_mpf ZETA_JOB=exp_mpf_w64 ZETA_EXP_W=64 jg -batch formal/em_compositional/run.tcl -proj sim_build/zeta_compositional/proj/exp_mpf_w64
```

Each writes `sim_build/zeta_compositional/results/<ZETA_JOB>.tsv` (one line
per property: job, property, type, status, trace length, time) and Jasper's
CSV report next to it. Without `-batch` Jasper keeps its GUI open after the
proof, for traces and further work; this was not tried here.

Jobs that need generated input (`e2e`, `gram`, and the whole suite) need
Python 3 with `mpmath` once, to write the ROMs and the case list under
`sim_build/`:

```sh
python3 formal/euler_maclaurin/gen_tables.py
python3 formal/em_compositional/rom_bind.py
python3 formal/em_compositional/gen_jobs.py --zeros 1
```

The whole suite in one session, from tcsh (the next section has the same in
`sh`):

```sh
set session = `mktemp -d $cwd/sim_build/zeta_compositional/session.XXXXXXXX`
env ZETA_RESULTS_DIR=$session/results jg -batch formal/em_compositional/run_suite.tcl -proj $session/jgproject >& $session/jasper.log
python3 formal/em_compositional/summarize.py $session/results
```

`jg.f` lists the RTL every job analyzes, for use outside these scripts:
`analyze -sv12 -f formal/em_compositional/jg.f` plus the job's harness
files, which `jg.f` names. Not verified here: the exact spelling of the
JasperGold options these scripts use (`-bbox_m`, `stopat`, `-tcl`), since
JasperGold was not available where they were written.

## Running in one JasperGold session

From the repository root on the Jasper launch host, generate the ROMs and
manifest. Python needs `mpmath`. Versions 3.9.6 and 3.11 were tried, and
`pyproject.toml` asks for 3.11. This example runs the fixed first-zero box
before the released symbolic box in the same session, along with the
controller, unit, and magnitude cases.

```sh
python3 formal/euler_maclaurin/gen_tables.py
python3 formal/em_compositional/rom_bind.py
python3 formal/em_compositional/gen_jobs.py --zeros 0 --window-zeros 0 --box-zeros 1 --symbolic-box
session_dir=$(mktemp -d "$PWD/sim_build/zeta_compositional/session.XXXXXXXX")
ZETA_RESULTS_DIR="$session_dir/results" \
    jg -batch formal/em_compositional/run_suite.tcl -proj "$session_dir/jgproject"
python3 formal/em_compositional/summarize.py "$session_dir/results"
```

Jasper loads the cases in order and uses the site's ProofGrid configuration
for each proof. If that configuration lives in a Tcl file, export
`ZETA_PROOFGRID_TCL` with its absolute path before launching. The Tcl file
is sourced again after loading each design. The results directory holds
snapshots of the case manifest and expected outcomes, along with per-case
TSV and native Jasper CSV reports.

The summary exits 0 for completed checks with expected outcomes, 1 for a
contradiction, a missing property in a reported case, or a counterexample
on a property without an expectation, 2 for incomplete results or results
of a case that `expected.tsv` does not name, and 3 for unusable input.
Unreachable covers without an expectation, Jasper's precondition covers
included, are listed after the totals. Bounded, undetermined, and
analysis-region outcomes stay open.
Read the native Jasper CSV or log if the TSV query is unavailable in your
Jasper version. Add `-v` to print all rows.

Use `--zeros 0 --window-zeros 0 --box-zeros 0` to run the controller, unit,
and magnitude checks. `--zeros 1 --window-zeros 1` also includes points and a
window near zero 1. `--offsets` changes the number of sigma steps on either
side of one half, and `--window` sets the half-width of each symbolic sigma
window. `--box-zeros` (default 1) adds a fixed sign box for each of the
first zeros, and `--box-sigma` sets the fixed box half-width in sigma steps.
`--symbolic-box` appends one released box with a one-step half-width and the
full entry ROM.
`--eps-exp` sets the output threshold exponent of the end-to-end cases and
of the two magnitude cases, and `--sigma-eps-exp` sets the end-to-end sigma
tolerance exponent. Both default to `-16`.

A single case remains available through `run.tcl`.

```sh
ZETA_KIND=ctrl jg -batch formal/em_compositional/run.tcl -proj /tmp/zeta_ctrl
```

| Variable | Purpose |
| --- | --- |
| `ZETA_KIND` | `ctrl`, `unit_mul`, `unit_add`, `unit_npow`, `mag`, `e2e`, `gram`, `limb_mul`, `exp_mpf`, `dataflow`, or `theorem` for a single case |
| `ZETA_JOB` | Result file stem for a single case, defaults to the kind |
| `ZETA_RESULTS_DIR` | Report directory. A suite uses a fresh directory. |
| `ZETA_MANIFEST_DIR` | Optional directory containing the suite's `jobs.tsv` and `expected.tsv` |
| `ZETA_PROOFGRID_TCL` | Site ProofGrid Tcl, sourced before each proof |
| `ZETA_PROVE_TIME_LIMIT` | Optional time limit passed to `prove` |
| `ZETA_EM_M` | Kind `e2e`: Bernoulli correction terms, 1 to 50 (default 50), the first M rows of `bern.mem`. N keeps the M = 50 rule. Point words can specify `ZETA_EXPECT_EM_M`. Box words require M = 50. Snapshot pins must match M. See the [threshold regression](#the-m2-threshold-regression) for a point that changes decision at M = 3. |
| `ZETA_ROM_BIND` | Kind `e2e`, default `1`: the tables (`entries`, `inv_np2_table`, `bern_table` of the harness, `consts` of `exp_mpf`, `tbl` and `econsts` of `cexp_turns`) come from the constants of `sim_build/zeta_formal/rom_bind.sv` (three modules the harness instantiates, one per table, and modules bound into the two RTL units) instead of the `initial $readmemh` loads (see "Tables in JasperGold"). Write that file with `python3 formal/em_compositional/rom_bind.py` after `gen_tables.py`; `run.tcl` (and `run_assume_theorem.tcl`, `run_theorem_vcd.tcl`, through `rom_bind.tcl`) refuses it, before `clear -all`, when a listed `.mem` file has changed since (tcllib `md5`, `md5sum` or `md5`; `ZETA_ROM_BIND_NO_MD5=1` skips this) or when any line differs from what `rom_bind.py --check` builds from the `.mem` files (run with `ZETA_PYTHON`, default `python3`, which must be Python 3.9 or newer; `ZETA_ROM_BIND_NO_VALUE_CHECK=1` skips this). After the proof the run prints the md5 of the file it analyzed and how it was checked (`zeta: tables analyzed: ...`, just before the report) and writes the same line to `<results>/<job>.rom_bind` (`assume_theorem.rom_bind`, `theorem_vcd.rom_bind` for the two launchers); `summarize.py` lists them. `run_suite.tcl` keeps these settings and `ZETA_PYTHON` fixed across its cases. `0` restores the `$readmemh` loads. |
| `ZETA_RH_PATH`, `ZETA_PATH_STEPS`, `ZETA_PATH_CANDIDATE_T` | Kind `e2e`: the Newton path from a start point in the input box to a candidate grid point (see "RH path"). `ZETA_PATH_STEPS` is the number of moves, 1 to 16 (default 4); `ZETA_PATH_CANDIDATE_T=32'h<t_raw>` enables `ap_path_one_candidate`. Needs `ZETA_SIGMA_HI <= 32'h0000fffe` and `ZETA_EPS_EXP <= -10`, the full entry table and no other mode. |
| `ZETA_PATH_PLAN` | With `ZETA_RH_PATH=1` and `ZETA_PATH_CANDIDATE_T`: stage 3 of the split path proof (see "Split path proof"). The datapath is replaced by `zeta_path_oracle`, which `rh_path_plan.py oracle` writes to `sim_build/zeta_compositional/path_oracle/<job>.sv` from the plan after checking that the plan's settings line is this run's (thresholds, M, moves, candidate, box and the md5 of the bound tables, which must be on with the row check). |
| `ZETA_EXPECT_EM_M` | The M that `ZETA_EXPECT_RE/IM` were made with (default 50); it must equal `ZETA_EM_M`. The point jobs of a path plan set it to the plan's M. |
| `ZETA_CEX_LOOP`, `ZETA_CEX_SKIP_RADIUS`, `ZETA_CEX_FILE` | Kind `e2e`, point and window runs: collect up to `ZETA_CEX_LOOP` counterexamples of `ap_small_implies_near_half` (see "Listing the counterexamples"). Each one is assumed never to be requested again, written to `ZETA_CEX_FILE` (default `<results>/<job>.cex.tsv`, tied to the settings it was made with), and the property is proved again; the last status goes to `<job>.final.tsv`. `ZETA_CEX_SKIP_RADIUS=<r>` excludes the square of r raw steps around each one. |
| `ZETA_ASSUME_SYMMETRY` | Kind `e2e`, point and window runs: adds `a_symmetry_functional_equation`, which confines requests to sigma at or above one half from `t = 10` up (both halves stay free below). It rests on the functional equation: for sigma below one half, `abs(zeta)` at the mirror point `1 - sigma` is not larger, so a small result on the left has one on the right. That is a theorem about exact zeta taken from the literature, not proved here. `run_rh.tcl` sets it. |
| `ZETA_ASSUME_XI_COLUMN`, `ZETA_XI_CLAIM_EPS_EXP` | Kind `e2e`, point and window runs; rests on the Lean theorem `BoundedH.boundedH` (from the known zeros, not RH): adds `a_xi_monotone_column`, which confines requests from `t = 10` up to sigma at or below the first column right of the sigma tolerance, `1/2 + 2**ZETA_EPS_FROM_RE_ONEHALF_EXP`. Jasper checks the retained requests at `2**ZETA_EPS_EXP`. The target `2**ZETA_XI_CLAIM_EPS_EXP` for omitted RTL requests needs a separate uniform error bound (see "Assume 2: the xi column"). `ZETA_EPS_EXP` must be at least `ZETA_XI_CLAIM_EPS_EXP` + 1, 2, 3 or 4 for `ZETA_T_HI` up to t = 96, 1536, 24576 or the top, `ZETA_EPS_FROM_RE_ONEHALF_EXP` must be given, and the box must hold the column whenever, at `t >= 10`, an assumption removes requests of it that could fail (outside the sigma tolerance); `run.tcl` and the harness both refuse anything else. `run_rh.tcl` sets it from its `xi_column` option (default 0), `run_rh_path.tcl` clears it, and `rh_path_plan.py` refuses a counterexample list made with it. |
| `ZETA_MAX_TRACE_LENGTH`, `ZETA_ENGINE_MODE` | Optional Jasper trace and engine settings. A simulated transaction takes `6598 + 55*N` cycles (8,908 at zero 1, 10,888 at zero 50), and a shorter trace limit cannot reach `out_valid`. |
| `ZETA_ELABORATE_OPTIONS` | Extra `elaborate` options |
| `ZETA_CTRL_N_BOUND`, `ZETA_CTRL_M_BOUND` | Optional count bounds for `ctrl` |
| `ZETA_DF_N_BOUND`, `ZETA_DF_M_BOUND` | Optional bounds on N and M for `dataflow`; 0 or unset is unbounded |
| `ZETA_LIMBS` | `limb_mul` width in 64-bit limbs, 1 to 4 |
| `ZETA_EXP_W` | `exp_mpf` width, 64 or 128 |
| `ZETA_GRAM_T0`, `ZETA_GRAM_T1`, `ZETA_GRAM_ROWS`, `ZETA_GRAM_EXPECT` | `gram` heights as `64'h` Q32.32 literals, RS table rows, and the optional two golden words as a `174'h` literal |
| `ZETA_MAG_ASSUME_NORMALIZED` | `1` (default) for the normalized magnitude check, `0` for the unrestricted one |
| `ZETA_SIGMA_LO/HI`, `ZETA_T_LO/HI` | Inclusive `e2e` box bounds, as sized 32-bit hex literals |
| `ZETA_EXPECT_RE/IM`, `ZETA_ENTRY_ROWS`, `ZETA_RESET_ZERO` | Optional packed golden result, ROM slice size, and zero-initialized unreset registers for `e2e` |
| `ZETA_SIGN_BOX`, `ZETA_BOX_EXPECT_RE/IM` | `1` selects a fixed `e2e` sign box with optional golden words for its six requests, as 522-bit hex literals |
| `ZETA_SYMBOLIC_BOX` | `1` selects an `e2e` sign box with symbolic center sigma and lower height, using the full ROM |
| `ZETA_EPS_EXP`, `ZETA_EPS_FROM_RE_ONEHALF_EXP` | Output threshold exponent for `mag` and `e2e`, default `-16`, and sigma tolerance exponent for `e2e`, defaults to `ZETA_EPS_EXP` |

For a single symbolic case, set `ZETA_KIND=e2e` and `ZETA_SYMBOLIC_BOX=1`.
The symbolic mode uses its own anchor bounds. Fixed bounds, golden words, and
ROM slices are accepted in the fixed modes.

In a suite run `jobs.tsv` supplies `ZETA_KIND`, `ZETA_JOB`, the `ctrl`
bounds, `ZETA_MAG_ASSUME_NORMALIZED`, the box bounds, `ZETA_ENTRY_ROWS`,
both epsilon exponents, `ZETA_EXPECT_RE/IM`, and the box and certificate settings for
every case. Values of
these exported in the shell are ignored during the suite. Change them with
the `gen_jobs.py` options. `ZETA_EM_M`, `ZETA_RH_PATH`, `ZETA_PATH_STEPS`,
`ZETA_PATH_CANDIDATE_T`, `ZETA_PATH_PLAN`, `ZETA_EXPECT_EM_M`,
`ZETA_ASSUME_SYMMETRY`, `ZETA_ASSUME_XI_COLUMN`, `ZETA_XI_CLAIM_EPS_EXP` and `ZETA_SNAPSHOT` are cleared in the same way, and
`gen_jobs.py` emits none of them: suite cases run at M = 50 from reset without
the path mode or the symmetry assumption unless a `jobs.tsv` line sets them
(the manifest of a path plan does). The counterexample loop (`ZETA_CEX_*`) is
for single runs. `ZETA_SUITE_SHARD=<k>/<n>` runs only cases k, k + n, k + 2n,
... of the manifest (counted from 1), so n sessions on n hosts share one
manifest; each writes its part of `jobs.tsv` and `expected.tsv` into its own
results directory (default `results-shard<k>of<n>-<pid>`), with the whole
`expected.tsv` as `expected_all.tsv` and `shard.txt`. Compare with
`summarize.py <dir 1> ... <dir n>`: it refuses directories that are not
shards of one manifest, each once, and counts the cases of a shard not given
as not run (exit 2). Use `run.tcl`, `run_rh.tcl` or `run_rh_path.tcl` for a single
case with those settings. The other variables apply to every case.

## Tables in JasperGold

The harness and the npow unit read their tables (ln n, 1/(N+1)^2, the
Bernoulli rows, the exp and cexp constants) from `.mem` files loaded by
`$readmemh` in `initial` blocks. In the JasperGold runs on the farm these
tables read as zero: in the from-reset first-zero neighbour run at M = 2,
`dut.invnp2_q`, `dut.lnn_q` and `dut.bern_q` were all 0 in the trace, and the
result came 2281 cycles after the request instead of 2668. Verilator gives
exactly 2281, and a zero result, when the `.mem` files are zeroed. The
other from-reset runs so far (the full-domain `run_rh.tcl` run among them)
probably ran with empty tables too, and the two failures of the first-zero
neighbour run (zne) are probably due to them; neither is confirmed until a
JasperGold rerun in which the harness tables load (the three
`ap_*_loaded` assertions hold). Whether JasperGold ignores the
`initial` loads or does not find the files is not known.

`ZETA_ROM_BIND=1`, the default for kind `e2e`, removes the dependence on
either: `formal/em_compositional/rom_bind.py` writes the tables into
modules that drive them, in `sim_build/zeta_formal/rom_bind.sv`. The harness
instantiates `zeta_rom_entries`, `zeta_rom_inv_np2` and `zeta_rom_bern`, one
module per table, each row its own `assign` with the value written out;
`bind` statements put
`zeta_rom_exp_consts` and `zeta_rom_cexp_tables` into `exp_mpf` and
`cexp_turns`. The define leaves the `initial` blocks out, so each table has
one driver. `rom_bind.tcl` checks the file against the `.mem` files it lists
(their md5, and every row: `rom_bind.py --check` builds the file again from
them and compares it byte for byte, so a hand edit of a row no assertion
samples is refused too), prints `zeta: sim_build/zeta_formal/rom_bind.sv md5
<md5>, ...` for the log, and gives the `analyze` arguments (a run then
records that md5 in `<job>.rom_bind`); `run.tcl` (kind `e2e`, snapshots
included), `run_assume_theorem.tcl` and `run_theorem_vcd.tcl` use it.

Three earlier versions failed on the farm, and the fourth loaded, all with
`+define+ZETA_ROM_BIND=1` in the run:

1. The tables in a package, `zeta_rom_tables`, and one module
   `zeta_rom_e2e_tables` for the three harness tables, bound into
   `zeta_em_e2e`. The bind had no effect: in the trace of the failing
   `ap_offline_rtl_enclosure` the three tables read as zero, the result came
   at cycle 2282, and its words (`z_re = 87'h100009eacdc1be3841aaa7`,
   `z_im = 87'h10000bfe613a2f6cd79c9e`) are exactly the Verilator result with
   only the three harness tables zeroed. The binds into `exp_mpf` and
   `cexp_turns` took effect. The log said nothing about the bind.
2. No package, and the same three-table module instantiated by the harness.
   `ap_tables_loaded` failed at cycle 1. At cycle 1 of that trace the
   module's outputs equal the harness arrays, so the connection works, but
   they hold free values (`inv_np2_table[0] = 87'h4000000000000000000000`,
   `bern_table[0] = 87'h7fffffffffffffffffffff`, `entries[1] = 0`), while the
   tables of `exp_mpf` and `cexp_turns`, built the same way, are right.
   JasperGold elaborated that module without its constant assignments.
3. One module per harness table, each a `localparam` array and a `genvar`
   loop like the two bound modules. `ap_bern_loaded` (50 rows) was proven;
   `ap_inv_np2_loaded` (9,081 rows) and `ap_entries_loaded` (9,119 rows)
   failed at cycle 1. The bound cexp table has 2,049 rows and loads.
4. One `assign` per row with the value written out (a generate `if` per
   row for `entries`, plain assigns for the other two), no `localparam`
   array and no `genvar` loop. In the M = 2 snapshot 200 cycles before the
   result (`zns_200`, 2026-12-07) all three `ap_*_loaded` assertions were
   proven by preprocessing, so JasperGold took the tables as constants, and
   no assertion failed within the run (`ap_offline_rtl_enclosure`
   undetermined, where it failed at bound 201 before).

So the form JasperGold drops silently is a large `localparam` array copied
by a `genvar` loop (the 2,049-row cexp table in that form loads); which of
the two is the trigger is not known. The same arrays in the same place load
when written row by row, and 9,119 generate blocks are fine. This version
keeps the row-by-row form and drops the generate blocks too: `entries` is
always the whole table (9,119 rows; the harness sizes its array to match
under `ZETA_ROM_BIND`, and `ENTRY_ROWS` only bounds the request). The
generated file carries the line `// rom_bind format 5: ...`; `rom_bind.tcl`
and `run_point.sh` refuse a file from an earlier version, so rerun
`rom_bind.py` after pulling.

`ap_inv_np2_loaded`, `ap_bern_loaded` and `ap_entries_loaded` (block
`tables_loaded`) assert in every cycle that a first, a middle and a last row
of each harness table read as nonzero (every row of the files is nonzero
except `entries` row 0, ln 1), so a table read as zero or cut short shows as
a failure at the first cycle, by name, instead of a wrong result thousands
of cycles later. They do not look at the tables inside `exp_mpf` and
`cexp_turns`. `check_rom.tcl` reads the same rows of the harness arrays and
of the module outputs, and the first and last rows of the `exp_mpf` and
`cexp_turns` tables, at cycle 1 of an open trace, marks each `ok` or `DIFF`
against its `.mem` file, and finds the harness both as the top and as the
instance `e2e` (snapshot wrappers, `run_assume_theorem.tcl`,
`run_theorem_vcd.tcl`).

The RTL is otherwise unchanged, and simulation keeps the `$readmemh` loads
unless `ZETA_ROM_BIND=1` is given to `sim/run_point.sh`.

Checked locally: at the first-zero neighbour, `run_point.sh` with
`ZETA_ROM_BIND=1` gives the same result and latency as the `$readmemh` build
at M = 2 (2668 cycles) and M = 50 (8908), and the same result when every
`.mem` file is zeroed after `rom_bind.sv` was written (with
`ZETA_ROM_BIND_NO_MD5=1`; that experiment now also needs
`ZETA_ROM_BIND_NO_VALUE_CHECK=1`), which shows the tables then come from the
generated modules; with the zeroed files and the `$readmemh` build,
`ap_inv_np2_loaded`, `ap_bern_loaded` and `ap_entries_loaded` fail at the
first cycle after reset, and removing the last `entries` row of the
generated file makes `ap_entries_loaded` fail. Lint elaborates the generated
tables for a point and for the M = 2 snapshot. JasperGold has run format 5
too: in the M = 2 snapshot 200 cycles before the result (`zns_200`, pushed
2026-12-07 11:02) every assertion was proven, `ap_snapshot_matches_sim` and
the certificate assertions included, and `cp_snapshot_result`,
`cp_offline_result` and `cp_result` were covered at bound 201. The request
was accepted before the snapshot, so the preconditions of `a_legal_q16`,
`a_input_box`, `ap_rom_covers_request` and `ap_offline_request_legal` are
unreachable there: those assertions hold only vacuously in that run, and
request legality and ROM coverage of the request remain obligations of a
run from reset. Other kinds that use `exp_mpf` or
`cexp_turns` (`unit_npow`, `exp_mpf`, `gram`) still load their tables with
`$readmemh`.

## Reading the results

**Controller and units.** The controller proof explicitly black-boxes the
three datapath units. Each black box may assert completion only while an
operand is in flight. The unit cases check that same rule on real RTL under
single-flight input. The controller assertions cover launch discipline,
request/result association, and entry and Bernoulli counts conditional on
completion. The unit contract and stream inputs allow stalls, so these are
safety checks. The cover properties give example completing traces.

The Euler–Maclaurin controller and power kernel now reset their internal
launch strobes. Each has an `ap_reset_launch_clear` regression assertion.
Before the fix a stale strobe could start an operation on reset release and
corrupt the first result. In the review runs listed under
[Verification history](#verification-history), 40 randomized-start Verilator
replays of the upstream RTL fired `ap_reset_launch_clear` in 37 and returned
a wrong first result in 33. With the fix all 40 fired nothing and returned
the golden result.

**Magnitude and Lean.** The Z64 reference compares the packed MPF
components. One Jasper case assumes finite nonzero mantissas are normalized
and checks equality. The unrestricted case checks that the production
checker remains conservative. Neither case has been run in JasperGold yet.
`mag/mag_equiv.sby` runs the same two cases with SymbiYosys and Bitwuzla.
Both assertions hold with the mantissa squares replaced by free values, so
a proof that does not converge is stuck in the two 64-bit multipliers and
not in the comparison.

The Lean model covers arbitrary positive mantissa widths and starts with
decoded fields. `Zeta.rtl_below_bits_exact` proves that its fixed-width
datapath gives the exact strict squared magnitude comparison for
normalized inputs. The proof handles zero and special flags, both signs of
the exponent distance, the large-shift cutoff, and the product, shift
count, and sum widths. `Zeta.rtl_below_bits_sound` proves the one-way
comparison of the same fixed-width datapath for arbitrary mantissas that
fit the declared width. `Zeta.z64_below_bits_exact` and
`Zeta.z64_below_bits_sound` restate both on packed 87-bit Z64 words for
every `EPS_EXP`, with the field decode `Zeta.decodeMpf`. The Lean model is
a transcription of `mpf_magnitude.sv`, not the SystemVerilog itself. The
`mag` case checks the actual packed SystemVerilog at Z64.

The Lean directory pins Lean 4.36.0 through Elan and uses only the bundled
library. Start the package build from the repository root.

```sh
cd formal/em_compositional/lean
lean --version
lake build
```

The build fails if a main theorem depends on an axiom other than `propext`
and `Quot.sound`. From the repository root, you can replay the main theorems
with the checkers in the toolchain's `bin` directory.

```sh
sh formal/em_compositional/lean/replay.sh
```

The script builds the package and exits non-zero if a theorem is missing
from the export or a checker has nothing to check. The checkers confirm
that the exported proofs type-check. They accept any axiom, so the axiom
check is the one in the build.

**Hardy Z (Lean with Mathlib).** `lean_hardy/HardyZ.lean` is a separate
package on Mathlib v4.36.0. Mathlib defines Hardy's
`Z(t) = Λ(1/2 + it) / |Γℝ(1/2 + it)|` and proves it real, continuous, with
`|Z(t)| = |ζ(1/2 + it)|`. The file adds two theorems:

- `Zeta.exists_zeta_zero_of_hardyZ_sign_change`: if `Z(t₁)` and `Z(t₂)`
  have opposite signs, `ζ(1/2 + it) = 0` for some `t` strictly between.
- `Zeta.exists_zeta_zero_of_points_opposite`: the same conclusion from the
  test `ap_opposite_across_t` asserts, `Re(ζ(s₁) · conj ζ(s₂)) < 0` on the
  critical line, given `Re(Γℝ(s₁) · conj Γℝ(s₂)) > 0`.

Both depend only on `propext`, `Classical.choice`, and `Quot.sound`. They
are about the true ζ. Two links to the hardware are not proved: that the
`Γℝ` hypothesis holds for the two grid points, and that the evaluator's
output points the same way as the true value. `lake build` in that directory
downloads Mathlib and its prebuilt cache, about 7 GB.

**Dataflow, end to end over every input.** `dataflow_proof` and
`dataflow_small` (kind `dataflow`, `dataflow/em_dataflow.sv`) check
`euler_maclaurin_top` against `host/zetafpga/golden/zeta_em.py` with
`npow_s_kernel`, `mpf_mul` and `mpf_add` black-boxed: their results and flags
are free, under the completion contract of the `ctrl` job. A bound checker
steps through the model's sequence of unit calls on its own: at every launch
it asserts the RTL starts the unit the model calls next with the model's
operands, at every completion it takes the unit's result as the model's
value, and at the output it asserts the model's `z_re`, `z_im`, `ovf` and
`unf`. Each npow call is tied to the ln(n) beat it consumed, each tail term to
its Bernoulli beat. Because every unit result is free, this holds for any
units: with each unit proved equal to its own model (`exp_mpf`, `limb_mul`,
and the units still to do), it says the top level computes exactly
`zeta_em.py` for every request, every sigma and t and every N and M, without
simulating any of them. `dataflow_small` bounds N and M to 2.

Without help, the dataflow properties only ever reach a bound. N and M are
unbounded, so no depth is complete. A first JasperGold run reached
41,526 cycles on `ap_df_bern_beat`, 21,022 on `ap_df_launch_kind` and
383–937 on the operand and result checks; the open-source BMC reached 51.
The lockstep invariants `h_df_*` close the proof by induction instead:
- `h_df_pc`: the model step is a function of the controller state (and of
  `ret_ad`, `ret_cm`);
- `h_df_units`: each unit is busy exactly in its wait states;
- `h_df_request`, `h_df_power_sum`, `h_df_entries`, `h_df_middle`,
  `h_df_cmul`, `h_df_tail`: every RTL register the controller will feed to
  a unit equals the model value the checker holds for it;
- `h_df_operands`: while a unit works, its operands are the model's.

`ap_df_lockstep` is the conjunction of all of them with the six `ap_df_*`
properties. It is a single assertion that is inductive on its own, so watch
it first in JasperGold: once it is proven, every `ap_df_*` holds, whether or
not the engines reuse it for the individual properties. In SymbiYosys,
`oss/dataflow.sby` task `kind` proves everything for unbounded N and M by
3-step induction in about 6 s. Three planted controller bugs (a wrong
Pochhammer operand, the wrong half added to `acc_i`, an early power-sum
exit) each make it fail. The invariants also hold in Verilator along the
full-RTL replay of the first-zero neighbour (N = 42, M = 50), from zeroed
and from random power-up state.

The proof needs one input precondition that the first version lacked:
`a_df_n_legal` excludes N = 2^24 − 1. `zeta_em.py` requires
0 < N + 1 < 2^24, and the RTL computes N + 1 in 24 bits, so that request
would wrap to 0. It is outside the model and outside the host's range
(N ≤ 9118).

**Abstracted multipliers.** Two jobs check arithmetic units with no
multiplier left in the formal model, so their proofs do not depend on the
engines handling wide products.

- `limb_mul_z64`, `_z128`, `_z192` (kind `limb_mul`, `ZETA_LIMBS` 1 to 3):
  `limb_mul` with its `mul_tile` instances black-boxed. `ap_tile_operands`:
  tile (i, j) gets limb i of a and limb j of b. `ap_product_is_sum`: the
  output is the sum of the shifted tile outputs, modulo 2^(2 WIDTH), whatever
  the tiles return. `ap_valid_latency`: `out_valid` follows `in_valid` by the
  pipeline length. `lean_hardy/LimbMul.lean` proves the arithmetic that
  remains for every limb width and count: a number is the sum of its limbs,
  the product is the sum of the shifted limb products, and that sum fits in
  2 WIDTH bits. The generic tile is `a * b` by construction; an FPGA tile
  needs its own proof.
- `exp_mpf_w64`, `_w128` (kind `exp_mpf`, `ZETA_EXP_W`): `exp_mpf` with its
  three products cut (`stopat` on `p_mulk`, `p_kln2`, `p_horner`). A bound
  checker records each multiply's operands and product and, at the result,
  replays the algorithm of `host/zetafpga/golden/expln.py` with the same
  products. It asserts that the RTL multiplied the algorithm's operands at
  every step (`ap_exp_mulk_operand`, `ap_exp_kln2_operand`,
  `ap_exp_horner_operands`), ran `TERMS - 1` Horner steps, and returned the
  algorithm's word and flags (`ap_exp_result`). Because the products are
  shared and otherwise free, this holds for any multiplier. The reference
  keeps the RTL's truncations of k (24 bits), r and acc (`XW` bits) and the
  normalized candidate (`WIDTH + 2` bits); that these lose nothing for real
  products is not proved here.

Checked with open tools on this machine (`oss/limb_mul.sby`,
`oss/exp_mpf.sby`): `limb_mul` proved at Z64 (about 1 s) and Z128 (446 s),
with two mutants (wrong shift, miswired operand) failing at once.
`exp_mpf` at Z64 reached all three covers (a computed result at step 27),
found no failure in a bounded run past the first complete request (step 30),
and four mutants (Horner constant index, k rounding, normalization shift,
one Horner step short) each failed on the matching property. With real
multipliers in Verilator, 3,000 random requests per width passed every
check. No JasperGold run yet; `-bbox_m mul_tile` and `stopat` are the
intended Jasper commands and their exact spelling is unverified.

**Z(t) at Gram points.** A Gram case (`gram_<n>`) runs the RTL Z(t) path,
`rs_z_unit` with `rs_power_sum`, at two consecutive Gram points `g_n` and
`g_n+1` (Q32.32 heights), then stops. About 3,750 cycles per height.

- `ap_gram_sign_change`: Z at the two heights is finite, nonzero and of
  opposite sign. On the true Z this proves a zero of zeta on the critical
  line between them (`Zeta.exists_zeta_zero_of_hardyZ_sign_change` and
  `Zeta.exists_zeta_zero_of_gram_signs` in `lean_hardy/HardyZ.lean`); no
  hypothesis on the gamma factor is needed, because the unit computes Z.
- `ap_gram_matches_golden` compares both results with the bit-true model.
- `ap_gram_rom_covers` checks that the RS table holds the N terms asked for.

`gen_jobs.py --gram-intervals N --gram-from n` writes the cases and their
RS tables (default: three intervals from `g_1`; `g_0` is below the unit's
`t_min = 18`). The model expects a sign change in each of the first 120
intervals, as Gram's law predicts. `rs_z_unit` and `theta_turns` did not reset
their launch strobes (seven and three of them); from random start values the
first result was wrong in Verilator. Both now reset them, and Gram cases
start from a free state like the other cases; ten random start states then
gave the golden results, and the upstream cocotb tests of both units and of
`zeta_engine` passed. What this does not show: that the
computed sign is the true sign (no error bound), or that no zero was missed
(Turing's method).

**End to end.** The harness checks request/result association, ROM bounds,
arithmetic flags, and output normalization. For point and window streams from
reset, `ap_request_ready` checks launch when idle, `ap_request_order` prevents
replacing the pending tag before a matching result, and `ap_request_completes`
bounds each pending request by `500 + 60*N(t_hi) + 130*M` clocks.
`ap_result_has_request` checks the pending tag and stream counts. A single
`cp_result` trace cannot establish progress on the other inputs. The legacy cases also check
`ap_small_implies_near_half`, and a fixed point can check the packed golden
result with `ap_matches_golden`. The driver requests again in the cycle a
result arrives and never stalls a stream, so it explores one host timing.
The `ctrl` case covers stalls and idle gaps.

The selected points are the Q16.16 grid points next to zeros 1 through 50
where an mpmath scan found `abs(zeta(0.5 + i*t)) < 2**-16`. There are 57
such values of `t` at 47 zeros. Zeros 39, 42, and 46 have none. Each is run
at sigma one half and at `--offsets` steps on either side, 171 cases by
default. The suite computes expected point results with the upstream
bit-true model during generation. A window leaves sigma symbolic at a fixed
height and has no single golden word. Its expected cover and near-half
outcomes come from the bit-true model at every sigma of the window, for
windows up to 64 steps either side. ROM slices are regenerated from the full
table. `gen_jobs.py --check-points` recomputes the point table with mpmath.

Read `cp_result` and `ap_matches_golden` together for a fixed point. The cover
confirms a transaction reaches `out_valid`, and the assertion compares the
packed result. `cp_small_result` checks antecedent reachability.
`ap_result_normalized` checks the comparator's input format, and
`ap_flags_clear` records sticky overflow and underflow separately.

At the default tolerances the bit-true model gives a small result at all 57
points on the line and at four points off it, the two neighbors of each of
the two zero-1 points. Those four cases are the expected counterexamples to
`ap_small_implies_near_half`. At the other 110 off-line points
`cp_small_result` is expected unreachable, so the assertion holds there only
because its antecedent never occurs. The simulated point
`sigma_raw=0x00008001`, `t_raw=0x000E227D` is one of the four. It is not an
evaluator defect: mpmath gives `abs(zeta) = 1.2810e-5` there, below
`2**-16 = 1.5259e-5`. With equal default exponents the assertion demands
sigma exactly one half.

Both default windows contain such a neighbor, so a correct run must report a
counterexample for `ap_small_implies_near_half` in them. Trust a
counterexample in a window, or in the released run, only after the
fixed-point cases with golden words have passed in the same session. Those
cases are the only check that the ROMs loaded and that the reset setup is
the intended one.

With `--sigma-eps-exp -15` no listed point is expected to fail. The full
input domain still holds counterexamples at that tolerance next to the close
pair of zeros at `t = 7005.063` and `7005.101`. The mathematics reviewer of
the 2026-11-27 review reported `sigma_raw=0x00008002`, `t_raw=0x1B5D1018`
giving `abs(Z) = 0.829 * 2**-16` in mpmath, the bit-true model, and an RTL
simulation of 115,443 cycles. That run was not repeated independently.

**Fixed sign boxes.** The generator picks two adjacent Q16.16 heights around
an mpmath estimate of a zero and centers the box at sigma one half. The
default width is one raw step on each side of the center. The driver makes
six requests in order, low and high sigma at the lower height, low and high
sigma at the upper height, then center sigma at both heights. A pair passes
the opposite-direction test when `Re(a * conj(b)) < 0`. This is an angle
greater than 90 degrees, computed exactly on the packed finite RTL outputs.

- `ap_opposite_across_sigma`: at both t rows, the two corners point the
  opposite way.
- `ap_opposite_across_t` checks the pair on the center column.
- `ap_box_matches_golden` compares all six results with the bit-true model,
  and `cp_box_done` covers the end of the sixth result.

An earlier version checked that Re(zeta) changes sign across sigma and
Im(zeta) across t. Near a zero zeta is about `zeta'(rho)` times the offset,
so which component changes sign depends on the phase of `zeta'(rho)`: in
mpmath both held at only 10 of the first 50 zeros, and a finer sigma step
or a taller box only traded one for the other. The opposite-direction test
held at all 50 in the numerical comparison. The generator computes each
Jasper expectation from the six bit-true model outputs.

Because the driver stops, a box case has a finite horizon: about six times
the single-request latency (53,448 cycles at zero 1), after which the
harness is idle. At the default tolerances the zero-1 box also fails
`ap_small_implies_near_half` at its corners, as the point cases do.

**Symbolic sign box.** The same driver takes two free 32-bit Q16.16 words,
`sigma_raw` as the center and `t_raw` as the lower height. It samples them
once and uses them for all six transactions, with heights `t_raw` and
`t_raw + 1` and sigma offsets `-1`, `0`, and `+1` in raw units. Legal anchors
are `2 <= sigma_raw <= 0x0000FFFE` and `0 <= t_raw <= 0x7FFFFFFE`, so all six
points are legal. Both coordinates stay free for the released assertion.

- `ap_symbolic_box_completes` checks that six results arrive within
  3,324,480 cycles of starting the box after reset. The budget allows
  `7000 + 60*N_MAX` cycles per request. `ap_symbolic_box_request_order`
  checks the request/result accounting. These are separate proof obligations
  alongside the direction check.
- `ap_opposite_box_centered` asks whether every completed legal box passing
  all three direction tests has center sigma `0x00008000`. The manifest
  records either a proof or a counterexample as an observed result. A
  counterexample gives an off-center box and its six packed RTL outputs.
- `cp_first_zero_box` requires completion and all three direction tests at
  center `0x00008000` and lower height `0x000E227D`. The upper height is
  `0x000E227E`. The cover gives a concrete trace for the predicate.

Allow about 53,450 cycles plus reset and sampling margin for the first-zero
cover. At the highest legal heights, six transactions can take over three
million cycles. A trace cap intended for one point can leave this case open.

These are properties of the finite RTL grid. A zero-existence claim for an
interval would require a certified sign change of the real Hardy `Z`
function. For the exact zeta function on the critical line, the complex dot
product also contains the cosine of the Hardy phase difference. Connecting
the packed result to a sign change requires a positive phase cosine and a
bound on numerical error that preserves the sign.

## Listing the counterexamples

`ap_small_implies_near_half` has many counterexamples at a loose epsilon, and
JasperGold reports one per proof. `ZETA_CEX_LOOP=<n>` in `run.tcl` (set by
`run_rh.tcl`) lists them:

1. prove the properties once, with no exclusion, and write `<job>.tsv` and
   `<job>.csv`: every property on a first run, every property but the
   assertion itself on a continued run;
2. if the property fails, read the request of the failing transaction from
   the trace. The harness is built with `ZETA_CEX_WITNESS=1`, which adds the
   registers `cex_witness.sigma` and `cex_witness.t`. They are read with
   `visualize -get_value <signal> <cycle> -radix hex` at the last cycle of the
   trace, and the read is accepted only if `out_valid` and `below_eps` are 1
   at that cycle and `sigma_latched` agrees with the witness;
3. add the assumption that this point is never requested, and append the
   point to `<results>/<job>.cex.tsv` (`0x<sigma_raw>`, a tab, `0x<t_raw>`);
4. prove the property again, until it no longer fails or n points were found;
5. write its last status, the number of exclusions and the reason the loop
   stopped to `<job>.final.tsv`.

The list is read at the start and its points are excluded before the property
is proved, so a second run continues the first. Its second line records the
settings it was made with (both epsilon exponents, the symmetry assumption,
M, the radius, the box, the md5 of the bound tables (`rom=`, `readmemh`
without them), `ZETA_ASSUME_MUL` and `ZETA_RESET_ZERO`, and under the xi column assumption
`xi_column=1` with the claimed threshold); under other settings the run stops and asks for
the file to be moved aside. A point can be added by hand if it is one that
can fail: inside the box, outside the sigma tolerance, and not ruled out by
the symmetry or the xi column assumption. With `ZETA_CEX_SKIP_RADIUS=<r>` the square of r raw
steps around each point is excluded, which gives about one point per zero
instead of all of them.

A `proven` target status in the third field of `<job>.final.tsv` covers
traces avoiding the listed exclusions under the active assumptions. Field 9
records why the loop ended. Fields 10 and 11 record the four request assertions
on the **original window before exclusions** and the MD5 of the exact list.
The planner requires a successful stop, four proofs and a matching digest.
A replaced list is rejected even with `--allow-incomplete`. A legacy report
without these fields can only produce an explicitly incomplete plan.

`run_rh.tcl` sets the full legal sigma range and fixes the multiplier,
reset, elaboration and ROM settings before each run. It restores the GUI
environment afterward. The height range and site ProofGrid options remain
configurable. For t ≥ 10, symmetry omits the left half and the ξ assumption
omits columns to the right of the boundary. An exclusion covering that
boundary leaves the corresponding row unresolved. A target status of `cex`
means the loop stopped early, at the limit or on a trace it could not use, and
counterexamples remain. `ar_cex` means a trace on an abstraction was reported
and not read. Unprocessed, processing or error means nothing is known. Any
other status, such as `undetermined`, means only that no further
counterexample was found within the bound or time reached. `<job>.tsv` and
`<job>.csv` are from step 1: in a continued run the property itself is not
proved there and shows as not processed, and the row of the first run is
replaced. A `<job>.final.tsv` left by an earlier run is deleted when a run
starts. A counterexample is at least one request deep
(`98 + 55*N + 130*M` cycles). With a bounded engine the shallowest ones, at
the lowest heights, are expected first; that order has not been observed.

The loop stops with a message, and leaves the list as it is, when the trace
cannot be read, when the cycle read is not the failing one, or when the point
read is one that cannot fail or is already listed. None of this has been run
in JasperGold from here: the `visualize`, `assume` and `prove -property`
commands, the `max_length` and `min_length` fields taken as the failing
cycle, and the status words other than `proven` and `cex` are as remembered
or as described by the tool's help. If `-radix hex` is refused the value is
read with `-radix 16`, without a radix, and at last one bit at a time, always
at the same explicit cycle: a fallback to the tool's default frame could pair
a value of another cycle with the others (the tool's default frame is used
only when the property gives no cycle length, and then for every field). If
every form is refused the stop message quotes each command and JasperGold's
answer.

To spread the heights over hosts, give each host its own window
(`ZETA_T_LO`, `ZETA_T_HI`) and job name; `run_rh.tcl` derives the job name,
and so the list file, from the window.

## Assume 2: the xi column

`ZETA_ASSUME_XI_COLUMN=1` adds a second assumption about exact zeta,
`a_xi_monotone_column`. Unlike Assume 1 (`ZETA_ASSUME_SYMMETRY`, Spira's
inequality), it rests on the zero locations. Its hypothesis is that
`|xi(sigma + i t)|` is strictly increasing in sigma on sigma > 1/2, with
`xi(s) = (1/2) s (s-1) pi^(-s/2) Gamma(s/2) zeta(s)`. For every t that is
equivalent to RH (Sondow and Dumitrescu, Period. Math. Hungar. 60 (2010) 37-40,
Corollary 1). For `|t| <= 32768`, which covers every legal `t_raw`, it is the
Lean theorem `BoundedH.boundedH` in `lean_hardy/bounded_h_zeta/` (standard
axioms only; build it with `build_in_zeta.sh` there). That proof does not
assume RH: it uses the Hadamard product of xi from smmercuri/zeta and its
kernel-checked verification that no zero below height 100013 is off the line.
So a run with the assumption is still not independent evidence about where
the zeros are: it checks the RTL against facts that already include them.

What it does. `|zeta|` itself is not monotone right of the line, but `|xi|`
is, and the gamma factor between `xi` and `zeta` grows by at most R(T) across
one row of the strip: R = 1.9776 up to t = 96, 3.9545 up to 1536, 7.9090 up
to 24576 and 8.4988 up to the top of the Q16.16 range (upper bounds from
`formal/em_compositional/xi_lift_cert.py`, ball arithmetic in python-flint;
run it with the project venv, exit status 0 when every bound holds; the bound
on the gamma factor was derived for this harness, it is not from the
literature). So for the column `s0 = 1/2 + SIGMA_EPS_RAW` steps:

    |zeta(sigma + i t)| > |zeta(s0 + i t)| / R    for s0 < sigma < 1, t >= 10.

The inequality concerns **exact ζ**. Jasper checks the retained RTL points
at the raised threshold. For t ≥ 10 with both restrictions active the retained
interval is `[1/2, s0]`. Only its right endpoint can fail. The two covers
`cp_xi_column_request` and `cp_xi_column_result` distinguish accepting the boundary
request from receiving its result. Neither discharges the numerical error
obligation on omitted columns. Recheck a row without the assumptions whenever
the boundary fails or its request was excluded.

What a failure means. A failure on `s0` is not a counterexample at the claimed
threshold; that row is not decided and needs a run without the assumption.
Next to a zero rho the column passes only if `|zeta'(rho)| * SIGMA_EPS_RAW *
2^-16` is about `2**ZETA_EPS_EXP` or more, so the sigma tolerance has to grow
with the lift. With one step of tolerance and `ZETA_EPS_EXP=-12` the column
`0x00008001` fails at the first zero: exact `|zeta|` there is below `2^-12` on
40 rows, down to 0.05 * `2^-12`. An example that can pass there (minimum
3.17 * `2^-12` on its column, python-flint), for a claim at `2^-16` over the
whole height range:

    ZETA_ASSUME_SYMMETRY=1 ZETA_ASSUME_XI_COLUMN=1 ZETA_XI_CLAIM_EPS_EXP=-16
    ZETA_EPS_EXP=-12 ZETA_EPS_FROM_RE_ONEHALF_EXP=-10

(column `0x00008040`, 65 columns kept per row from `t = 10` up instead of
32,768 with Assume 1 alone). Zeros with a small `|zeta'|` still fail on the
column.

In `run_rh.tcl`, set `xi_column 1` and `eps1_exp -10` at the top of the file.
Its `eps_exp` then becomes the claimed threshold: it passes
`ZETA_XI_CLAIM_EPS_EXP = eps_exp` and `ZETA_EPS_EXP = eps_exp` + the lift for
the top height of the window (`ZETA_T_HI`, the whole range if unset), and the
job name gets `_xi` (for example `rh_xi`, `rh_xi_h00600000`), so its
counterexample list is separate from the plain run's.

**Error budget for an omitted RTL point.** Let `C` be the requested
threshold and `2^L C` the raised threshold. Given a complex absolute error
bound `e` on both evaluated points, a boundary pass implies the omitted RTL
magnitude is at least `(2^L C - e) / R - e`. A sufficient condition is

    e ≤ C (2^L - R) / (R + 1).

No such bound over the full domain has been established. The ξ theorem
depends on previously verified zero locations. It supplies no independent
evidence for those locations. The RTL protocol, flags and normalization
also remain unchecked on omitted requests. Below t = 10 the run retains
both sides of the strip.

Guards. `run.tcl` and the harness refuse: another mode (sign box, symbolic
box, certificate, RH path); a missing `ZETA_XI_CLAIM_EPS_EXP` or
`ZETA_EPS_FROM_RE_ONEHALF_EXP` (whose default follows the raised
`ZETA_EPS_EXP` and would move the column); a tolerance of one half or more;
a lift below the table above; and a box that reaches `t >= 10`, does not hold
the column, and there loses requests that could fail: columns right of the
column, or (with Assume 1) columns left of the line beyond the tolerance.
Requests Assume 1 removes inside the tolerance cannot fail, so a box that
loses only those is accepted.

A Lean proof of the monotonicity at these heights without assuming RH, from
the known zeros below height 100013 (smmercuri/zeta), is scoped in
`lean_hardy/BOUNDED_H_SCOPE.md`: about 350-500 new lines on Lean v4.35.0. Of
its work packages, WP2 and WP7 are in `lean_hardy/BoundedH.lean` (Mathlib
only) and the rest in `lean_hardy/bounded_h_zeta/Main.lean`; all of them are
proved.

Checked so far: `scripts/formal_lint.sh` (two cases, Verilator and slang),
the guard cases above in both tools, and the `run.tcl` checks in `tclsh`. Not
run in JasperGold.

## A continuous band near the first zero

This experiment asks whether any zero can lie off the line in the real
rectangle

    0 < σ < 1,   926325/65536 ≤ t ≤ 926341/65536.

It covers all real coordinates in that band. Its premises use neither the
RTL approximation nor a catalogue of known zeros.

1. Split the real axis into 128 closed intervals `[k/128, (k+1)/128]`.
   [The Arb checker](first_zero_band.py) encloses the first-order coefficient
   of `ζ(s + X)` on each whole rectangle, including its full height range.
   With python-flint 0.9.0 at 128 bits, all lower bounds for `Re ζ′` were
   positive. The smallest was approximately 0.416234. The checker fails
   if the sign is undecided.
2. [Lean](lean_hardy/LocalBox.lean) proves coverage using `floor(128 σ)`.
   Positive `Re ζ′` makes `Re ζ` strictly increasing along a horizontal line.
   A zero at σ has a reflected zero at 1−σ by the functional equation
   and conjugation. Two distinct zeros would contradict strict increase.
   Thus σ = 1/2. Positive `Re ζ′` also makes `Im ζ` strictly increasing
   along the critical line in the band, allowing at most one zero there.
3. Arb checks that Hardy Z is negative at `926333/65536` and positive at
   `926334/65536`. By continuity there is a zero strictly between those
   heights. `Zeta.first_zero_band_existsUnique` combines these signs with
   the 128 derivative hypotheses and proves that this is the only zero
   anywhere in the band.

**Trust boundary.** Lean 4.36 checks the implication, including reflection,
interval coverage and uniqueness. Arb supplies the numerical hypotheses
externally. For Hardy Z the checker evaluates Mathlib's normalization
`Re(ζ Γℝ) / |Γℝ|` and cross-checks the sign using the phase rotation. The Lean
kernel does not replay the interval calculations or check the connection
between the Python and Lean definitions. This result is local to the stated
band. It makes no claim about the rest of the critical strip.

From the inner `zeta/` directory, run the two checks independently.

```tcsh
uv run --extra arb python formal/em_compositional/first_zero_band.py
cd formal/em_compositional/lean_hardy
lake build LocalBox
```

## Decision paths from height 14 to 15

[adaptive_band.py](adaptive_band.py) starts with the entire closed rectangle
`[0,1] × [14,15]`. Arb evaluates an enclosure of `Re ζ′` on a rectangle.

- If its lower bound is positive, keep this rectangle as a leaf.
- Otherwise bisect the longer dimension, splitting sigma first on a tie.
  Both halves have to succeed. A depth limit of 18 leaves an unresolved
  rectangle as an error and stops the run.

This produced 7,805 positive leaves with python-flint 0.9.0 at 128 bits.
The smallest lower bound was about 0.0001178. A separate integer check
verifies the partition. The tests also drop a leaf, duplicate a leaf and
force the depth limit to ensure each failure is detected.

**Lean.** `Zeta.PositiveCover.positive` proves by induction that a successful
tree gives a pointwise lower bound on every real point, including split
boundaries. `Zeta.zero_on_line_of_positive_cover` proves that every zero with
`0 < σ < 1` and `14 ≤ t ≤ 15` has `σ = 1/2` given such a cover. The
concrete tree and its analytic leaf checks are external to Lean.

**JasperGold.** The SVA generator translates each dyadic rectangle into a
match on the high bits of two independent 9-bit indices. One index pair
identifies a whole elementary rectangle of width and height 1/512. The
closed rectangles share their boundaries. `ap_no_gap` checks that every
one of the 262,144 elementary rectangles has a match. `ap_no_overlap`
checks that at most one leaf owns its interior. `cp_first` and `cp_last`
exercise the outer leaves. There are no assumptions on the two indices.
This job checks the geometry of the generated file. It cannot certify
the derivative, the generator itself or the Euler–Maclaurin RTL.

Generate the file from the inner `zeta/` directory on a machine with Arb.

```tcsh
uv run --extra arb python formal/em_compositional/adaptive_band.py --write-sva
```

On the Jasper host only `run_band_cover.tcl` and
`sim_build/zeta_compositional/band_cover.sv` are needed. Keep this relative
layout and use the file from a successful generation. The launcher clears
the current design. In a JasperGold GUI session started in `zeta/`, enter

```tcl
source run_band_cover.tcl
```

Verilator exercised the generated assertions at all 262,144 index pairs.
Slang also elaborated the file. A Tcl test used stand-ins for the GUI
commands. JasperGold results remain open.

## The M=2 threshold regression

For the 17×17 Q16.16 box around `0x8000/0xe227d`, the 272 off-line
points all have nonzero ζ by Arb. Exactly 70 have `|ζ| < 2^-14`.
At `sigma_raw=0x8005, t_raw=0xe227e` the threshold is
`0.00006103515625`. The M=2 RTL magnitude is about `0.00006104252652`
and Arb gives about `0.00006102556283`. This is a missed small value,
not a zero. The archived **69** starts correctly record the M=2 sweep.

| M | RTL below threshold | Disagreements with Arb | Checked absolute error budget E | Decisions needing refinement |
|---|---:|---:|---:|---:|
| 2 | 69 | 1 | 2⁻²⁵ | 2 |
| 3 | 70 | 0 | 2⁻³³ | 0 |
| 50 | 70 | 0 | 2⁻⁶¹ | 0 |

These are Verilator path runs with bound ROMs, N=42 and exact decoding of
both output words. Each budget was checked against Arb at those 272 inputs
only. Simulation checks particular executions. A uniform error bound over
other points or arbitrary RTL states remains open.

**Decision rule.** With a certified error at most E, let r be the norm of
the RTL word. Accept a small value only if `r + E < eps`. Reject it if
`r - E >= eps`. Otherwise refine. For M=2 only `0x7ffb` and `0x8005` at
`t_raw=0xe227e` need refinement. M=3 resolves both. For the distinct question
of excluding an exact zero, `r > E` suffices.

To repeat all three sweeps from `zeta/`, generate the tables and run

```tcsh
uv run python formal/euler_maclaurin/gen_tables.py
uv run python formal/em_compositional/rom_bind.py
uv run --extra arb python formal/em_compositional/first_zero_band.py --rtl
```

The Python regression pins the packed outputs for M=2, 3 and 50 and
checks the entire archived start set against fresh Arb evaluations. The
cocotb smoke test drives the same point through the Z64 RTL at all three
settings.

## RH path

The threshold test `ap_small_implies_near_half` asks whether a small RTL
magnitude forces sigma to be near one half. A failure identifies a search
candidate. It can happen at a nonzero value, and a rounded value can also
miss the threshold. `ZETA_RH_PATH=1` follows a candidate to a nearby grid
point using a Newton step.

The start point is sampled once, free in the input box. Each step makes two
requests, at the point (result `f`) and one sigma step to the right (result
`g`). Near a zero `zeta(s) ~ zeta'(rho) * (s - rho)`, so `g - f` stands in
for `zeta'` times one step and the move in raw steps is the rounded quotient
`f / (g - f)`: `next = (sigma - dx, t - dt)`. The path stops where the move
is zero (`path_converged`), on an exact zero result, or after
`ZETA_PATH_STEPS` moves on the point it has reached. It is given up
(`path_lost`) when a result is at or above `2**-9` in a component, the
difference is zero, a move exceeds a quarter of the mean zero spacing
`2*pi / ln(t / (2*pi))` at its height, or it would leave the legal domain.

| Property | Meaning |
| --- | --- |
| `ap_path_ends_on_line` | A start that is a counterexample of `ap_small_implies_near_half` ends within the sigma tolerance of the line |
| `ap_path_one_candidate` | With `ZETA_PATH_CANDIDATE_T`: such a start ends on sigma one half at that height |
| `ap_path_not_lost` | The path is not given up from such a start |
| `ap_path_descends` | A path that moved ends on a smaller `abs(zeta)` (both truncated to `2**-40`) than it started on |
| `ap_path_request_order`, `ap_path_completes` | Checked against the last accepted request: a probe follows a point request one sigma step to its right, a point request follows a probe, and there are at most `2 * ZETA_PATH_STEPS + 1` requests; the path finishes within a cycle allowance sized from the highest height it can reach |
| `cp_path_start_cex`, `cp_path_cex_on_line`, `cp_path_done`, `cp_path_converged`, `cp_path_moved`, `cp_path_lost` | Reachability of each outcome |

This is a heuristic, and its failures are first of all failures of the
heuristic. The slope is a one-step difference of results truncated to
`2**-40`, the move limit and the epsilon chosen for a height are rules of
thumb, and between two close zeros the slope is small and a move can jump to
the wrong one. One move is a first-order step, so with `ZETA_PATH_STEPS=1` a
path can also stop one step off the candidate where `zeta''/zeta'` is large
or the start is far; further moves correct that. The assertions about a
counterexample start hold trivially when the box holds none, so read them
with `cp_path_start_cex`. A candidate on the line is a place to look, not a zero: it
still needs the sign-change or certificate checks above.

`run_rh_path.tcl` at the project root is the launcher. It takes a candidate
height `t_cand`, builds the box around it, and sets the epsilon from the
height (larger at larger `t`, where `abs(zeta')` at the zeros is larger). In
Verilator, `ZETA_RH_PATH=1 formal/em_compositional/sim/run_point.sh
<sigma_raw> <t_raw>` prints each request and the candidate:

```sh
ZETA_EM_M=2 ZETA_RH_PATH=1 ZETA_PATH_CANDIDATE_T=e227d \
    formal/em_compositional/sim/run_point.sh 8001 e227d
```

Expected: requests at `(0x8001, 0xe227d)`, its probe `(0x8002, 0xe227d)`,
`(0x8000, 0xe227d)` and its probe, then
`PATH end done=1 converged=1 lost=0 moves=1 candidate sigma_raw=00008000 t_raw=000e227d`.
A path needs two requests per move and one or two at the end, so from reset
it is three to four transactions deep (about 8,000 to 10,700 cycles at the
first zero with `ZETA_EM_M=2`).

### Split path proof

In the combined run (`stage full`), the path is three transactions of 2,668
cycles from reset with the start free in the box. The first farm run
(2026-12-07, `path_report`) reached four of the six path covers. The
`cp_path_converged` and `cp_path_lost` covers and all six path assertions
remained undetermined after two hours.
`run_rh_path.tcl` therefore also runs it in three stages, iterating over the
counterexamples instead of the whole box:

1. `stage cex`: the same box as a window run (no path) with the
   counterexample loop on `ap_small_implies_near_half` (see "Listing the
   counterexamples"). It writes `<results>/rh_path_t<t_cand>_r<r>_m<M>_cex.cex.tsv`,
   every off-line point of the box with a small RTL result, and the last
   status in `.final.tsv`. Completeness needs the progress proofs and list
   binding described above. The initial window is symbolic.
2. `rh_path_plan.py plan`, where Verilator runs: one build of the path
   harness over the box (`run_point.sh` with `ZETA_PATH_BOX`; the start comes
   from `+zeta_sigma`/`+zeta_t`, `ZETA_SIM_STARTS`) walks the path from every
   listed start and records each request and its RTL word. It refuses a list
   made with other settings (thresholds, M, box, tables, `ZETA_ASSUME_MUL`,
   `ZETA_RESET_ZERO`, a skip radius or the symmetry assumption) and a listed
   start that is not a counterexample in Verilator. `--final` is required: it
   must be the loop's `.final.tsv` for this list (the status of
   `ap_small_implies_near_half`, matching settings, exclusion count and list
   digest), with a clean final proof and all four progress checks proven.
   `--allow-incomplete` labels partial evidence `INCOMPLETE`. It
   writes
   `formal/em_compositional/rh_path/t<t_cand>_r<r>_s<steps>_m<M>/`:
   `plan.tsv` (settings, the list's md5 and last status, each start with
   where its walk ended, each requested point with its word) and the
   manifest, `jobs.tsv` and `expected.tsv`, with outcomes from the same runs.
   Commit the directory.
3. `stage plan`: `run_suite.tcl` on that manifest.
   - One point job per requested point (stage 2): from reset at that point,
     `ap_matches_golden` (`ZETA_EXPECT_RE/IM`, `ZETA_EXPECT_EM_M`) proves the
     RTL gives the listed word, with the usual e2e assertions. In a walk the
     word is used after requests at other points; the from-reset proof covers
     that, because the datapath registers without a reset are free at the
     start of the proof and those with one (states, strobes, valid pipes)
     are back at their reset values whenever the top accepts a request. So
     every job runs with `ZETA_RESET_ZERO=0` and `ZETA_ASSUME_MUL=0`, which
     the manifest sets, and `stage plan` keeps those, `ZETA_SNAPSHOT` and
     `ZETA_ELABORATE_OPTIONS` from leaking in from the session.
   - One walk job (stage 3, `ZETA_PATH_PLAN`): the path harness with
     `euler_maclaurin_top` replaced by `zeta_path_oracle`, which answers each
     request with the listed word once the harness's entry and Bernoulli
     streams are done (46 cycles a request at the first zero instead of
     2,668), asserts that every request is a listed point
     (`ap_oracle_hit`), and assumes the start is a listed one
     (`a_oracle_start`). The path assertions are then about 140 cycles deep.

   Compare with `summarize.py <results>`.

Together: every off-line point of the box with a small RTL result is listed
(as far as the stage-1 status says), the walk from each one uses only words
the RTL is proved to give (if every point job is proven), and every such
walk ends on the line at `t_cand` (the walk job). The walk is the harness's
heuristic, checked on proven words; it is not a proof that a zero is there
(that is the sign-change and certificate runs), and nothing is said outside
the box.

#### Sweep and snapshot variant (the committed plan)

Neither symbolic part closed on the farm: `stage cex` ran 17.7 h at the first
zero without a counterexample (`rh_report`, 2026-12-08) although Verilator
shows 69 in the box, and the first-zero neighbour from reset with the bound
tables, the shape of a point job, was still open after 23 h (`neighbor`, same
day; the d200 snapshot of it closed in about 1.6 h). So
`rh_path_plan.py plan --sweep` (the default `--word-proof snapshot`) weakens
two steps, and `plan.tsv` says so in its `# list:` and `# words:` lines:

- The list comes from Verilator: all 289 box points are walked (one build,
  `ZETA_SIM_STARTS`), and the starts are those whose own word is small and
  off the line. It is complete as far as the simulation is, not proved.
- Each point job starts from a simulated state 200 cycles before its result
  (`--snapshot-depth`): the point is simulated alone with a VCD (one build
  each, deleted afterwards), `sim/trace_snapshot.py` pins the point-mode
  registers (`e2e/state_regs_point.txt`, see "Starting from a simulated
  state"), and the job (`ZETA_SNAPSHOT`) proves the last 200 cycles:
  `ap_snapshot_matches_sim` and `ap_matches_golden` against the listed
  word. Simulation and job ask once (`ZETA_ONE_REQUEST`; `run.tcl` sets it
  for a point-mode snapshot), as the certificate mode does: without it the
  harness asks again as soon as a result is out, and an unbounded proof
  would have to cover every later request at full depth. The word of the point alone must equal the one the walks got, or the
  plan stops: a check, in simulation, that the result does not depend on
  the requests before it. The snapshots are in `snapshots/` of the plan.
- The walk job is unchanged.

At the first zero (`rh_path/t000e227d_r1_s1_m2/`): 69 starts, all within
five raw steps of the zero, every walk ends on 0x8000/0xe227d after one move,
89 distinct requests, so 89 snapshot jobs and one walk job. A snapshot job
of the first-zero neighbour (certificate mode, also one request) took about
1.5 h; the point-mode jobs have not run yet. Run `stage plan` in shards
(`plan_shard` in `run_rh_path.tcl`, for example `1/30` to `30/30` on 30
hosts; the walk job is the last line of the manifest), or with
`plan_shard each` in one session, every job as its own shard, each starting
when the one before has ended (results in
`sim_build/zeta_compositional/rh_path_<name>/shard<k>of<n>/`, a
progress in `progress.tsv`). Resume requires `suite_done`, the correct shard
number and a matching `suite.sha256`. The digest covers both manifests, the
plan or certificates, referenced snapshots, RTL, formal sources, ROMs,
proof settings and the site Tcl file. A changed input causes the previous
directory to be archived and the shard to rerun. `summarize.py` rejects
mixed or missing digests. A completed run can still contain open properties.
Remove its `suite_done` to retry it with unchanged settings.

If all these jobs close, Jasper establishes the last 200 of 2,668 cycles
of each word from the simulated state and the oracle walks on those words.
Simulation supplies the starts and all prefixes. The archived plan alone
does not establish any of these Jasper results.

Checked here, not in JasperGold: with a two-point list (0x8001 and 0x7fff at
0xe227d), the plan step ran in 36 s (one build, both walks, four distinct
requests, the 0x8001 word equal to the M = 2 neighbour result above); the
oracle harness in Verilator walks the same requests with the same words and
ends on the same candidate, and a start not in the list trips
`a_oracle_start`; the stage-1 list's settings line is accepted by the plan
step; lint elaborates the oracle configuration.

#### Certificates at the counterexamples

The walk explains a counterexample; it does not show that zeta is not zero
there. `rh_cert_plan.py plan` does that for every start of a path plan,
with the off-line certificate of `gen_offline_certs.py` on a tile of one
grid point:

1. Arb (python-flint, 128 bits) encloses Re zeta and Im zeta at the exact
   point. The component with the larger margin gives a window of Z64 words
   around its enclosure and a bound E below the window, so every value in
   the window is within E of zeta and none is zero. This is trusted Arb
   arithmetic, not a machine-checked proof.
2. One JasperGold job per point proves that the RTL component lies in the
   window (`ap_offline_rtl_enclosure`) and above E
   (`ap_offline_excludes_zero`), with the other certificate assertions.

Before writing a job the script checks the plan's Verilator word against
the window, and refuses the whole directory if one fails. By default each
job starts 200 cycles before its result from a certificate-mode snapshot
(`e2e/state_regs.txt`; the point simulated alone must give the plan's
word); `--word-proof reset` writes from-reset jobs that take
`plan_reset_zero` from `run_rh_path.tcl`. `rh_cert_plan.py check
[--reevaluate]` checks a directory against the plan, the archived (or
fresh) enclosures, the words and the snapshots. Both generation and
checking require exactly one valid off-line certificate per listed start.
A missing candidate is an error even if someone also removes its job and
expected outcomes. The `certs` stage runs the archive check before launching
or resuming jobs. Run it with
`set stage certs` in `run_rh_path.tcl`, with the same `plan_shard`,
`plan_from` and `plan_time_limit` as `stage plan`.

At the first zero (`rh_certs/t000e227d_r1_s1_m2/`): all 69 starts have a
certificate (41 on the real part, 28 on the imaginary part); the
certificate at 0x8001/0xe227d is the one of `first-zero-neighbor/`. The
simulated RTL words lie within 1.2e-3 of zeta relative to the component,
using at most 0.5 % of each window. Closure of the full suite remains open.
The first-zero neighbour's certificate job closed from a 200-cycle snapshot in
about 1.6 h (`zns_200`).

What it establishes, once the jobs close: zeta is not zero at any of the
listed counterexamples (by Arb), and the RTL agrees with zeta there to
within E (the last 200 cycles proved, the rest simulated). The list itself
is the plan's Verilator sweep.

**Sign change of Z on the line.** The same directory also gives, once its
four on-line jobs close, a zero of zeta on the line inside the box. Arb computes Hardy's Z(t) = Re(exp(i
theta(t)) zeta(1/2 + it)) at every grid height of the box on sigma = 1/2 and
keeps the consecutive pairs of opposite sign: at the first zero one pair,
t_raw 0xe227d (Z = -4.198e-6) and 0xe227e (Z = +7.904e-6). Each of the two
points gets a window on both components of zeta, and Arb checks that every
pair of values in the two windows rotates to a Z of the same sign (over the
window box Z stays in [-5.25e-6, -3.15e-6] and [5.93e-6, 9.88e-6]). Four
on-line certificate jobs (`ZETA_CERT_ON_LINE=1`: the tile is the point on
sigma = 1/2 and `ap_offline_request_legal` asks for an on-line request)
prove the RTL inside each window, so the hardware's own zeta gives the sign
change. `Zeta.exists_zeta_zero_of_hardyZ_sign_change` in
`lean_hardy/HardyZ.lean` then gives a zero of zeta on the line strictly
between the two heights, for the true Z whose signs Arb gives. The simulated
words lie in all four windows. Each on-line job has its own snapshot file;
the component is a parameter, not state, so the two of one height differ
only in their VCD comment. Together with the 69 certificates: the box holds
a zero on the line, and none of the off-line grid points the RH property
flags is a zero. Points between grid points, and off-line grid points the
property does not flag, are outside this certificate suite. See the separate
[continuous band argument](#a-continuous-band-near-the-first-zero).

## Finite-width interval exclusion

`zeta_run theorem` runs a standalone SVA check of exact interval arithmetic.
For one selected real or imaginary component, the check uses these premises.

- The input is a legal Q16.16 off-line grid point, with
  `1 <= sigma_raw <= 0xFFFF`, `sigma_raw != 0x8000`, and
  `0 <= t_raw <= 0x7FFFFFFF`.
- The endpoints are ordered (`lo <= hi`).
- The endpoints `lo` and `hi`, signed RTL component `r`, and nonnegative
  error bound `E` use the same exact dyadic scale. Both endpoint distances
  satisfy `|r - lo| <= E` and `|r - hi| <= E`.
- The RTL component satisfies the strict inequality `|r| > E`.

The two distance bounds put the whole interval inside `[r - E, r + E]`.
The strict inequality puts that interval entirely on one side of zero.
`ap_grid_no_offline_zero` checks the finite-width implication, and
`cp_grid_positive_interval` and `cp_grid_negative_interval` exercise both
signs with nonzero error and distinct endpoints. The harness accepts
128-bit operands and widens its differences to 129 bits.
An external, rigorous analytic
evaluation must establish that the true selected coordinate of ζ is in the
real interval `[lo, hi]`. To conclude that ζ is nonzero throughout a
requested off-line grid, certify the analytic enclosure and discharge the
RTL obligations for every tile, then check that those tiles cover the
requested grid. The workflow below tracks those obligations.

## One-request off-line proof and ProofGrid benchmark

This flow checks exact representable vectors `q = (sigma_raw + i*t_raw) / 65536`
with `1 <= sigma_raw <= 0xFFFF`, `sigma_raw != 0x8000`, and
`0 <= t_raw <= 0x7FFFFFFF`. It partitions the requested domain into
rectangles on that integer grid. Each Jasper case accepts one arbitrary
vector in its rectangle after reset, sends it through the real Euler–Maclaurin
RTL with the full ROM, and checks the corresponding result. The raw Q16.16
coordinates are encoded exactly, so this check is about analytic zeta at
those grid points.

For a rectangle, [python-flint](https://python-flint.readthedocs.io/en/latest/acb.html)
evaluates analytic zeta with complex ball arithmetic on the entire input
rectangle. The generator chooses one component (real or imaginary) and one
sign. After applying that sign, the analytic component lies in an exact
outward-rounded interval `[a,b]`. Jasper must prove that the same signed RTL
component lies in `[l,u]`, with exact packed Z64 comparisons. The generator
rounds `max(u-a, b-l)` upward to a representable dyadic `E`, so both enclosures
together give a uniform bound `abs(RTL_component - zeta_component) <= E`.
The strict RTL assertion `abs(RTL_component) > E` then excludes an exact
zero. This is a bound on a component sufficient for zero exclusion. The
analytic ball calculation includes the analytic evaluation error, and the
RTL enclosure is a proof obligation over the full implementation.

The analytic enclosure on each emitted tile already excludes zero. The
Jasper benchmark measures how efficiently the RTL can be proved to
implement the corresponding numerical contract. It measures proof coverage
and time for the same bit-vector problem on two resource configurations.

From the `zeta/` project root on the Jasper host, use Python 3.11 or newer
with `mpmath` and
[`python-flint`](https://python-flint.readthedocs.io/en/latest/install.html)
in the Python environment used by these commands. This small pilot includes
the representable neighbors of the first zero on both sides of the line.
The generator splits out `sigma_raw = 0x8000`.

```sh
python3 formal/euler_maclaurin/gen_tables.py
python3 formal/em_compositional/rom_bind.py
bundle="$PWD/sim_build/zeta_compositional/offline-first-zero"
python3 formal/em_compositional/gen_offline_certs.py \
    --sigma-lo 0x7ffc --sigma-hi 0x8004 --t-lo 0xe227c --t-hi 0xe227f \
    --out-dir "$bundle"
python3 formal/em_compositional/gen_offline_certs.py --check "$bundle"
```

The certificate bundle contains `jobs.tsv`, `expected.tsv`, and
`certificates.json` with the rectangle bounds, exact dyadics, and uncovered
ranges. `expected.tsv` asks each candidate job for the three table checks
(`ap_inv_np2_loaded`, `ap_bern_loaded`, `ap_entries_loaded`) as well as the
result obligations, so a run whose tables did not load cannot pass the
summary; the e2e jobs of `gen_jobs.py` ask for them too. A bundle written
before they were added fails `--check` and must be written again. `--check` verifies the partition, dyadic arithmetic, and match to
the manifests. Add `--reevaluate` to recompute the analytic enclosures
with Arb at the recorded precision. Increase `--max-tiles` to allow more
Arb evaluations or `--precision` to ask for more working bits. Use fresh
output directories for new bundles. Full grid coverage would require the
inclusive ranges `0x0001` to `0xFFFF` and `0x00000000` to `0x7FFFFFFF`, with
all off-line rectangles covered and their Jasper obligations discharged.
The pilot checks only its specified ranges.

Run the benchmark with two site Tcl files that set only execution resources.
Configure one worker in the first file and the 80-host ProofGrid pool in the
second. Keep the proof engines, assumptions, and per-case settings common.
The launcher starts two sequential Jasper processes, one session per profile.
It pins `ZETA_ROM_BIND=1` with both table checks on, refuses to start unless
`sim_build/zeta_formal/rom_bind.sv` matches the `.mem` files row by row, and
records the sha256 of that file with the other proof inputs.
ProofGrid dispatches work within the farm session.

```sh
python3 formal/em_compositional/benchmark_offline.py \
    --manifest-dir "$bundle" \
    --one-worker-tcl /absolute/path/to/one-worker.tcl \
    --eighty-host-tcl /absolute/path/to/proofgrid-80.tcl \
    --time-limit 30m
```

To run just the farm proof in one session, use the same bundle directly.

```sh
session_dir=$(mktemp -d "$PWD/sim_build/zeta_compositional/offline.XXXXXXXX")
ZETA_MANIFEST_DIR="$bundle" ZETA_RESULTS_DIR="$session_dir/results" \
    ZETA_PROOFGRID_TCL=/absolute/path/to/proofgrid-80.tcl \
    jg -batch formal/em_compositional/run_suite.tcl -proj "$session_dir/jgproject"
python3 formal/em_compositional/summarize.py "$session_dir/results" -v
```

Use the Jasper or scheduler logs to confirm how many workers actually ran.
The launcher stores summaries, logs, input hashes, and `comparison.json`
under `sim_build/zeta_compositional/benchmarks/`. Compare elapsed seconds
and the rectangles and vectors closed under each profile. A wall-clock
ratio is reported when both profiles discharge the same manifest. A
bounded result, timeout, missing result, or unresolved rectangle leaves the
corresponding domain open. Check `cp_offline_result` for reachability along
with the completion, association, enclosure, and strict exclusion assertions.

## Starting from a simulated state

A point run from reset needs about 8,900 cycles before its result, and the
result-dependent properties stay bounded far short of that (the first-zero
neighbour reached about 2,300 cycles on the value assertions and 190 on
`cp_result`). Verilator runs the same point to its result in seconds, so the
deep part can come from simulation and JasperGold starts close to the end.

1. Simulate the point with a VCD (here the first-zero neighbour of
   `run_first_zero_neighbor.tcl`):

   ```sh
   ZETA_CERTIFY_OFFLINE=1 ZETA_CERT_COMPONENT=0 ZETA_CERT_NEGATIVE=0 \
   ZETA_CERT_RTL_LO="87'h0ffff09eb27e78e4adf9d6" ZETA_CERT_RTL_HI="87'h0ffff1843f6964be90fade" \
   ZETA_CERT_ERROR="87'h0fffeed398a8a130e7f7cd" ZETA_SIM_VCD=/tmp/fzn.vcd \
       formal/em_compositional/sim/run_point.sh 8001 e227d
   ```

   Expected: one `RESULT` at cycle 8908 with
   `z_re=0ffff0d398a8a130e78ca8 z_im=1fffee968b264a73f3f151`, and no assertion
   firing. The VCD scope `tb_point.dut` is the JasperGold top `zeta_em_e2e`;
   `tb_point.dut.dut.u_ctrl_checker` is a simulation-only bound checker.

2. Either load that VCD as the initial state with your JasperGold release's
   own command, or pin the state with assumptions, which needs nothing
   release-specific:

   ```sh
   python3 formal/em_compositional/sim/trace_snapshot.py /tmp/fzn.vcd --before-result 200 \
       --out formal/em_compositional/e2e/snapshots/first_zero_neighbor_d200.sv
   ```

   The wrapper `zeta_em_e2e_snapshot` ties off the design reset, pins the
   280 state signals listed in `e2e/state_regs.txt` in the first cycle, and
   adds `ap_snapshot_matches_sim` (the result equals the simulated words) and
   `cp_snapshot_result`. It also pins rows 0 to M-1 of `bern_table` in every
   cycle to the rows of `sim_build/zeta_formal/bern.mem` (`--bern` names
   another file), after checking each Bernoulli handshake of the VCD against
   them. The harness loads that table with `$readmemh` in an `initial`
   block, which a formal tool need not honour. The other tables are not
   pinned. `inv_np2_table` is read at the accept; at M = 2 `entries` is last
   read 241 cycles before the result and the ROMs of `u_npow` (`exp_mpf`,
   `cexp_turns`) 213 cycles before it, at M = 50 all of them 6,400 or more
   cycles back. Of the committed snapshots only the M = 2 one 2000 cycles
   back relies on their `initial` load. `run.tcl` refuses a snapshot whose
   `bern.mem` md5 differs from the local `sim_build/zeta_formal/bern.mem`:
   if JasperGold loaded that other file, the pins would contradict it and
   every assertion would be proven vacuously, with `cp_snapshot_result`
   unreachable. Snapshots 20, 200 and 2000 cycles before the result of the
   first-zero neighbour, at M = 50 and M = 2 (`_m2`), are committed under
   `e2e/snapshots/`.

3. Run it: `source run_first_zero_neighbor_snapshot.tcl` from `zeta/`
   (`ZETA_SNAPSHOT_DEPTH` 20, 200 or 2000), or set `ZETA_SNAPSHOT=<file>` for
   any `ZETA_KIND=e2e` job. JasperGold's reset then arms only the pinning flag;
   the design registers must stay free after it (do not combine with
   `ZETA_RESET_ZERO=1`; `get_reset_info -x_value` should list them).

What this establishes: the last D cycles of one simulated run, checked by
JasperGold, with the certificate assertions evaluated on the RTL result. The
first 8,900 − D cycles are simulation evidence. `ap_snapshot_matches_sim`
failing means the pinned state is incomplete or the tools disagree; removing
one pinned register (`acc_r`) makes it fail in SymbiYosys. Before the
`bern_table` rows were pinned, the M = 2 start 200 cycles before the result
failed in JasperGold at the first result cycle (bound 201), while the
20-cycle start, which reads no table, was proven. Both Bernoulli reads of
that run fall in the last 200 cycles (157 and 27 cycles before the result).
The corrected `zns_200` run closed at bound 201. Before elaboration,
`check_snapshot.py` now matches the pinned sigma, both t encodings, N, M,
full mode and in-flight state against the request. This catches a swapped
file even if its output would pass the same component window. Reaching the
pinned state from reset remains a separate proof obligation.

Rerun `sim/state_regs.py` (yosys with the slang plugin) after an RTL change:
`trace_snapshot.py` refuses a VCD that lacks a listed signal. The register
set depends on the mode: `e2e/state_regs.txt` is the off-line certificate
(the default), `e2e/state_regs_point.txt` (`--mode point`) a plain point
request with `ZETA_ONE_REQUEST=1`, which has `sigma_latched` and
`one_request.launched` and none of the `offline_certificate.*` registers.
A snapshot cannot start a `ZETA_SIGN_BOX` or `ZETA_SYMBOLIC_BOX` run: no
list has their registers. `trace_snapshot.py --state` takes the list, writes its mode into
the header (`// ZETA_SNAPSHOT_MODE=certificate|point`), and `run.tcl`
refuses a snapshot whose mode is not the run's (`ZETA_CERTIFY_OFFLINE`). Checked locally
with SymbiYosys from the 20-cycle snapshot: both covers at step 21 and every
assertion through step 25, in under 30 s each. yosys-slang cannot read a
memory element through a hierarchical reference, so that check packed the
`mul_tile` and `mpf_mul` pipeline arrays in a scratch copy; JasperGold reads
them as written.

## Open-source pre-check

The controller, unit, and magnitude cases also run in SymbiYosys with the
yosys-slang frontend, so mistakes show up before a farm run. JasperGold
stays the reference. From the repository root with OSS CAD Suite on `PATH`:

```sh
sh formal/em_compositional/oss/run.sh
sby -f --prefix sim_build/zeta_compositional/sby/mag formal/em_compositional/mag/mag_equiv.sby
scripts/formal_lint.sh all
```

`oss/run.sh` proves every controller assertion by k-induction with the three
units as free cut points, proves the unit contracts on the real RTL, and
reaches the unit covers. `mag_equiv.sby` proves both magnitude assertions and
finds the expected counterexample without normalization. `formal_lint.sh`
elaborates every formal top with Verilator and Slang.

This check found that the helper invariants as first committed were not
inductive: nothing kept `M >= 1` after the accept cycle, and `h_bern_req`
failed the induction step. `h_tail_count_legal` closes that gap.

## Verification history

No JasperGold run exists for any case, the launch-reset edits and the
single-session suite included. The symbolic box has had source review only.

The author of the harness recorded Slang elaboration and directed Verilator
runs on the RTL before the reset fix. No logs or scripts were kept.

An automated review (Claude, on the owner's Mac, 2026-11-27, Verilator
5.051, Slang, cocotb 2.1 dev, Python 3.11 with mpmath 1.4.1, Lean 4.36.0)
ran the following on the current tree. Its testbenches are not in the
repository.

- Slang and `verilator --lint-only -Wall` elaborated `zeta_em_e2e` for the
  default box, a fixed point with and without golden words, a sigma window,
  and a ROM slice.
- The harness payload equalled `build_program` on 26,054 input pairs.
- A Verilator replay of all 171 default point cases and 12 corner inputs, up
  to the largest legal `t`, returned the word of the bit-true model every
  time with clear flags. The near-half assertion fired at exactly the four
  expected inputs. Latency was `8688 + 55 * (N - 38)` cycles.
- `run_point.sh 8000 e227d <seed>` for seeds 1 to 40 gave the results quoted
  under [Reading the results](#reading-the-results) for the upstream and the
  current RTL.
- `lake build` and both checker replays succeeded.
- 2026-11-28: sign boxes at zeros 1, 4 and 14 replayed in Verilator with
  golden words and sigma tolerance `2**-15` fired nothing. A cell 13 steps
  below zero 1 fired both opposite-direction assertions, and a flipped
  golden bit fired `ap_box_matches_golden`. `points_opposite` agreed with
  exact rational arithmetic on 180,000 vectors, including exactly
  cancelling products and exponent gaps around 128.
- `oss/run.sh` passed in 58 s: controller k-induction, unit contracts by
  PDR and k-induction, and the unit covers. With the strobe resets removed
  from `euler_maclaurin_top` the controller proof failed in the base case.
- `mag_equiv.sby` passed in 15 s, including the expected counterexample.
- The 160 Python tests, ruff, and mypy passed with `formal/` included.

A directed simulation replay is available on a host with Verilator and
generated ROMs.

```sh
formal/em_compositional/sim/run_point.sh 8001 e227d
```

A third argument selects a randomized initialization seed for registers the
RTL leaves unreset. The replay reads `ZETA_EPS_EXP` and
`ZETA_EPS_FROM_RE_ONEHALF_EXP`, builds under `ZETA_SIM_BUILD` (default
`sim_build/zeta_compositional`), and exits with status 3 when an assertion
fired, as it does at the point above with the default tolerances.
