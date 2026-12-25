# Which blocks should we isolate first?

**Start with the Z64 complex exponential.** Six variable products in `cexp_turns` account for 74,880 of 117,696 variable operand bit-pairs (63.6%). All eight `mul_tile` instances together account for 8,192 (7.0%). This makes a useful first experiment possible. Compare one property with the tile contracts alone and with the complex exponential contracts added. Keep the request, reset, proof limits and engine settings fixed. Measure peak memory and progress separately for both runs.

## What was measured

[The inventory](../evidence/block_inventory.tsv) covers 145 elaborated instance paths across five profiles at `zeta-formal` revision `0fc13b0`. It includes the RTL below each top, with no bound SVA or request harness. Each row gives direct resources plus `tree_*` totals including descendants. The top's tree columns give the full profile. Summing those columns across nested rows would count descendants repeatedly.

| Profile | Instances incl. boxes | Boxes | FF bits | Writable array bits | Read-only array bits | Products, variable / fixed ROM / literal | Variable bit-pairs |
|---|---:|---:|---:|---:|---:|---:|---:|
| em64 | 23 | 0 | 7,307 | 1,200 | 201,312 | 17 / 3 / 0 | 117,696 |
| em64_tilecut | 23 | 8 | 7,307 | 176 | 201,312 | 9 / 3 / 0 | 109,504 |
| em64_ctrl | 4 | 3 | 3,266 | 0 | 0 | 0 / 0 / 0 | 0 |
| em128 | 47 | 0 | 17,321 | 4,360 | 338,720 | 41 / 3 / 0 | 294,336 |
| rs64 | 48 | 0 | 14,616 | 2,780 | 252,303 | 30 / 5 / 2 | 196,079 |

The first four rows use `euler_maclaurin_top`. Z64 has one 64-bit limb, `PHW=96`, `FG=88`, `CONSTW=96`, `TERMS=22`, `CTERMS=11`. Z128 uses the two-limb defaults. `rs64` is the distinct `rs_z_unit` hierarchy at its defaults. The script selects the matching function tables. The Euler profiles leave the transaction inputs, including `m_in`, unconstrained. Grid bounds belong to the separate harness.

`em64_tilecut` hides the tile bodies. `em64_ctrl` hides `npow_s_kernel`, `mpf_mul` and `mpf_add`, the same three boundaries used in `formal/em_compositional/run.tcl` lines 473–484 for dataflow. It still has 3,266 explicit state bits and 34,359 mux output bits. The blackbox rows measure **only the logic left outside those units**. In particular, `run_assume_theorem.sv` lines 76–87, 105–111, 130–136 and 163–176 reconstruct the exact products on the assumption side. Those expressions can reintroduce the arithmetic in Jasper.

## Z64 by arithmetic block

| Direct owner | Variable multiplier ports | Fixed ROM products | Variable bit-pairs |
|---|---|---:|---:|
| `cexp_turns` | 2 × (120 × 120), 4 × (96 × 120) | 1 | 74,880 |
| `exp_mpf` | 120 × 120 | 2 | 14,400 |
| `npow_s_kernel` | 120 × 97, including one zero bit | 0 | 11,520 |
| `fx_mul_mod1` | 64 × 136 | 0 | 8,704 |
| `mul_tile` across two `mpf_mul` units | 8 × (32 × 32) | 0 | 8,192 |

The full `u_npow` subtree contains 113,600 pairs, including one set of four tiles. To separate control from arithmetic, start at that boundary. To investigate a numerical property, go one level deeper. For instance, `rtl/common/fn/cexp_turns.sv` lines 75–83 share the same two accumulators across six products. A cut must preserve which operands were used, at which step, and which outputs are consumed. Check the contract against the concrete producer and cover consumption under the same environment. A proof using an undischarged contract remains conditional.

## Reproduce or use another block

Run from `zeta-mul-pilot/` with Python 3 and a Yosys build containing the slang plugin. These measurements used Yosys `0.67+24` at `0e82bbefe-dirty` and slang `617575096`. The commands perform elaboration and light optimization only. No Jasper session was launched.

```sh
python3 block_inventory.py --root .. --demo --out evidence/block_inventory.tsv
python3 block_inventory.py --root .. --top mpf_mul -G LIMBS=1 --out /tmp/mpf.tsv
python3 block_inventory.py --root ../soc --top soc_top -f rtl/files.f --blackbox sram_macro --out /tmp/soc.tsv
python3 block_inventory.py --top soc_top --json /tmp/soc.json --out /tmp/soc.tsv
```

The last two commands are templates. Use trusted file lists with paths relative to `--root`. Repeat `-G` and `--blackbox` as needed. For an existing netlist, supply Yosys `write_json` output before memory collection and technology mapping. The RTL path uses `read_slang --keep-hierarchy` followed by `opt -fast`, `wreduce`, `opt_clean` and `write_json`. The hierarchy option is experimental. Verify top parameters, instance names, RAM inference and opaque boundaries against the project elaboration. For very large SoCs, run per partition because the script loads one JSON design in memory.

## How to interpret the numbers

- `shapes` records surviving multiplier input port widths. A literal operand has only known constant bits. A fixed ROM operand comes directly from a continuously enabled, constant-address asynchronous read of an initialized array with no writers. This structural check does not verify the contents. A variable address counts as variable. `mul_xz` flags explicit unknown bits.
- `pairs` sums the product of distinct variable net counts on each operand of each variable multiplier. Repeated sign bits count once per operand. There is no adjustment for correlated inputs, low product bits discarded, operand reachability, cycle depth or reuse across products.
- FF counts include recognized register and latch outputs. Arrays count declared width times depth before mapping. A pipeline may appear as writable storage. Read-only bits often hold constants. `mux_bits` counts output widths, `shift_var` counts shifts with wired shift amounts and `divmod` counts division or remainder cells.
- This is a structural inventory. Jasper can prune a property's cone, propagate constants across hierarchy, or add arithmetic through a checker. A multiplier outside the cone contributes nothing to that proof. Use the actual property, assumptions, cover witnesses and progress reports to calibrate each estimate. The 2.50× growth in pairs from Z64 to Z128 gives no fixed ratio for runtime or RAM.
