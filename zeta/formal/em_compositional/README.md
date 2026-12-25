# Euler–Maclaurin compositional checks

All commands run from `zeta/`. The header of each script gives its settings.

## Prepare

```sh
python3 formal/euler_maclaurin/gen_tables.py
python3 formal/em_compositional/rom_bind.py
python3 formal/em_compositional/gen_jobs.py --zeros 1
```

## In the JasperGold Tcl console

| Script | What it runs |
|---|---|
| `source run.tcl`, then `zeta_run rtl` or `zeta_run theorem` | Compositional cases |
| `source run_rh.tcl` | Symbolic near-half check |
| `source run_rh_path.tcl` | Path from a box of starts, in stages |
| `source run_band_cover.tcl` | Decision paths, heights 14 to 15 |
| `source run_first_zero_neighbor.tcl` | One certificate point from reset |
| `source run_first_zero_neighbor_snapshot.tcl` | The same from a simulated state |
| `source run_theorem_vcd.tcl` | The same from a replayed VCD |
| `source run_assume_theorem.tcl` | Assumed multiplier contracts |
| `source check_rom.tcl`, `source check_tables.tcl` | Table values in an open trace |
| `source watch_jasper.tcl` | Monitor a running proof |

## Symbolic RH assumptions

```tcl
set ::env(ZETA_RH_ASSUMPTIONS) analytic
source run_rh.tcl
```

The choices are listed in the header of `run_rh.tcl`.

## Batch suite

```sh
session_dir=$(mktemp -d "$PWD/sim_build/zeta_compositional/session.XXXXXXXX")
ZETA_RESULTS_DIR="$session_dir/results" \
    jg -batch formal/em_compositional/run_suite.tcl -proj "$session_dir/jgproject"
python3 formal/em_compositional/summarize.py "$session_dir/results"
```

## Without JasperGold

```sh
sh formal/em_compositional/oss/run.sh
sby -f --prefix sim_build/zeta_compositional/sby/mag formal/em_compositional/mag/mag_equiv.sby
scripts/formal_lint.sh all
formal/em_compositional/sim/run_point.sh 8001 e227d
```

## Lean

```sh
(cd formal/em_compositional/lean && lake build)
sh formal/em_compositional/lean/replay.sh
uv run --extra arb python formal/em_compositional/first_zero_band.py
(cd formal/em_compositional/lean_hardy && lake build LocalBox)
```
