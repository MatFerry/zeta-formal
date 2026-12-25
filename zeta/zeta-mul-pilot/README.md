# Multiplier pilot

One fixed Z64 request from reset (N=42, M=2, raw Q16.16 inputs `0x8001` and
`0xe227d`). Run from the inner `zeta/` folder.

## JasperGold

```tcl
source zeta-mul-pilot/run_mul_pilot.tcl
mul_open
```

`mul_open` selects `guarded` with all 14 product guards. `mul_open real` checks
the uncut producers. See the [procedure](reports/06-jasper-pilot.md),
[excluding one accepted pair](SIEVE.md) and the
[free-tool scripts](free/README.md).

## Local checks

```sh
python3 -B zeta-mul-pilot/source_id.py --check
python3 -B zeta-mul-pilot/build_pilot.py --check
python3 -B zeta-mul-pilot/replay_check.py --trace
tclsh zeta-mul-pilot/test_driver.tcl
```

```sh
cd zeta-mul-pilot
python3 -B proof_ledger.py --goal pilot --card
python3 -B estimate.py --budget 300
```
