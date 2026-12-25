# 05 · Which arithmetic should leave the proof?

**Start at the result actually consumed.** There are three different places to spend memory here. RTL implements multiplication, an assumption can recreate that multiplication, and a long sequential argument can unfold the operation many times. Identify all three before choosing a cut.

## What the repository currently does

At revision `0fc13b0c` the [original driver](https://github.com/MatFerry/zeta-formal/blob/0fc13b0c7e03db30d0e5f5f7187a7a39f4f73f6f/zeta/run_assume_theorem.tcl#L54-L69) stops 12 product nets and black-boxes `mul_tile`. In Z64 there are eight tiles. The [checker](https://github.com/MatFerry/zeta-formal/blob/0fc13b0c7e03db30d0e5f5f7187a7a39f4f73f6f/zeta/run_assume_theorem.sv#L128-L176) recomputes products including `acc * r` and `z * are`. The 20 recorded assumptions still express exact multiplication. The simplification depends on what Jasper can propagate through that relation. The logs cannot isolate its contribution to peak memory.

Use the [structural report](02-block-inventory.md) to choose blocks. Use [the concrete product counts](../evidence/products.txt) to find repeated uses within this request.

| Consumer group | Product nets | Uses at M=2 | Proposed cut |
|---|---:|---:|---|
| Sigma scaling and phase | 2 | 88 | Mixed signedness on scaling, unsigned phase |
| Exponential reduction | 2 | 86 | Fixed ROM operand |
| Exponential Horner recurrence | 1 | 903 | Signed 120 × 120 |
| Complex angle reduction | 1 | 44 | Fixed ROM operand |
| Complex Horner recurrence | 2 | 880 | Signed 120 × 120 |
| Complex final rotation | 4 | 176 | Signed table and accumulator |
| Mantissa products | 2 | 112 | Cut the 128-bit result in each `mpf_mul` after four clocks |
| **Total** | **14** | **2,289** | Includes 1,783 Horner uses, 77.9% of the total |

The two mantissa cuts replace the aggregate products of eight smaller tiles. They retain the pipeline valid, sign, exponent, normalization, rounding and flag logic. They differ from hiding each tile. A loop iteration with a zero operand still counts as a use.

## A conditional fixed-request contract

The pilot uses `sigma_raw=0x8001` and `t_raw=0xe227d`, Z64, N=42 and two Bernoulli terms. One transaction starts after reset. The checked table records the operands at each use. Python interprets the signed widths, multiplies integers and reduces them to the destination width. A Verilator VCD supplies the candidate operands. The generated SVA compares those operands with the current RTL signals. For delayed products it saves the operands and valid flag from the actual earlier launch.

Simplified form of one contract in [mul_pilot.sv](../mul_pilot.sv) follows. The code generator emits the hierarchical references and widths.

```systemverilog
wire hit = listed && used && ready && actual_a == a && actual_b == b;
ap_hit: assert property (@(posedge clk) disable iff (!rst_n)
    age <= LAST |-> (used == listed && (!used || hit)));
cp_use: cover property (@(posedge clk) disable iff (!rst_n) hit);
a_product: assume property (@(posedge clk) disable iff (!rst_n)
    hit |-> cut_product == p);
```

- A miss leaves the product free and can fail `ap_hit`. The operand sequence, schedule, valid alignment and final result are never assumed. The underlying fixed input satisfies the existing legal Q16.16 and input-box assumptions.
- In `real` mode, the implication is an assertion on the uncut product. Check each concrete guarantee under the same reset and interface contract. Alternatively prove the local multiplication and pipeline lemma once and check that its interface implies the guarded relation.
- Overapproximation is what matters. If each concrete execution satisfies all guarded implications, replacing the products by free values constrained that way retains those executions. A universal assertion on the wider model then transfers under the same environment. A cover or failing trace may use an impossible product and needs concrete replay.
- The hit checks diagnose usefulness and alignment. They cannot validate the product values on their own. Product assertions can pass vacuously on missed guards. Check both groups, cover the actual transaction, inspect preconditions and establish concrete discharge.
- The lookup adds comparator and selection logic for 2,289 rows. It could increase memory. If so, reduce the number of cuts or split by unit. Use an independently established boundary invariant for any suffix proof.

## What the numerical assertion says

At request age 2668, `ap_mul_first_certificate` requires the associated response, clear overflow and underflow, a positive normalized finite real component, containment in the supplied RTL window and magnitude above the error bound. `ap_mul_timing` checks acceptance at age zero and excludes early responses through age 2668. The counter then saturates at 2669. The original offline properties remain separate, including uniqueness beyond that deadline.

The 87-bit Z64 word has special, zero and sign bits at 86, 85 and 84, a 20-bit signed exponent at 83–64 and a 64-bit normalized significand. For a finite positive normal value the ordering key inverts the exponent sign bit and appends the remaining exponent and significand bits. Constants match `run_first_zero_neighbor.tcl`. The analytic input in `first-zero-neighbor/certificates.json` still requires independent review. This study did not rederive it.

This experiment tests one RTL request. The 32-bit interfaces are tied to constants. The lookup cannot establish a full symbolic input box, a different M, or any general statement about zeros of the Riemann zeta function. For variable operands see [the separate range experiment](07-symbolic-arithmetic.md).
