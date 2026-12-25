# 07 · Replacing a wide product with a checked range

**Measure whether the abstraction preserves the bits the consumer actually uses.** Keeping the highest 32 bits of each 120-bit operand produced a zero prefix product for every nonzero Horner use in this trace. The magnitudes sit lower in the word. Choosing the slice from the polynomial step changes the result substantially.

## A reusable bound

[mul_prefix.sv](../mul_prefix.sv) accepts full-width products, either signedness on each operand, and a selected slice. For the three Horner sites K=32, WA=WB=120. Let X and Y be the unsigned magnitudes. Drop d and e low bits, respectively. Check the remaining values fit K bits without discarding any nonzero upper magnitude bits. Call the retained integers a and b. Then

```text
X = (a + u) × 2^d        0 ≤ u < 1
Y = (b + v) × 2^e        0 ≤ v < 1
a b ≤ floor(X Y / 2^(d+e)) ≤ a b + a + b
```

Expanding the product leaves `a v + b u + u v < a + b + 1`. The largest upper bound is `2^(2K) − 1`. Hence one K × K multiplication suffices for this necessary condition. The implementation uses unsigned magnitudes even for the most negative two's-complement operand, checks sign for a nonzero signed result and handles exact zeros separately. It requires the complete product before truncation, saturation or rounding.

In `windows` mode the driver cuts `p_horner`, `p_zre` and `p_zim`. For each, the actual RTL loop counter selects candidate shifts learned from the replay. On a used cycle up to age 2668 the property asserts that the counter is recognized and the chosen window fits. Only when both hold does an assumption constrain the product. A miss leaves it free. In `real` mode, `bounds` checks the same three implications against concrete products. The shifts depend on the step, with no operand equality to the recorded values. The top-level Zeta request remains fixed. A broader experiment must change that request scope, recheck fit and review the certificate.

## Concrete sensitivity study

Of 1,783 observed Horner events, 63 had a zero operand. Among the 1,720 nonzero events the table compares the unsigned magnitude interval [L,H] implied by the prefix bound. The final column converts it back to signed endpoints and checks whether both give the same arithmetic right shift by 88 as used by the RTL. All counts come from [prefix_study.py](../prefix_study.py) and [the recorded table](../evidence/prefix.txt).

| Slice choice | Events with H − L ≤ L / 65536 | Events forcing the exact shifted integer |
|---|---:|---:|
| Fixed 32 highest bits | 0 | 0 |
| Step-specific 16 | 0 | 0 |
| Step-specific 24 | 1,650 | 24 |
| Step-specific 32 | 1,720 | 92 |
| Step-specific 48 | 1,720 | 209 |
| Step-specific 64 | 1,720 | 589 |
| Step-specific 80 | 1,720 | 1,223 |
| Step-specific 96 | 1,720 | 1,381 |

These are single-operation results on the training trace. The omitted fractional values are allowed to range independently. Uncertainty can accumulate and change later operands. The ratio in column two describes a product interval and supplies no certified error bound on zeta. **A narrow relative interval can allow many different shifted integers.** Use this model first for sign, magnitude, saturation and control. For bit-exact recurrence checks, refine the failing stage or retain exact arithmetic. Variable shifts and comparators have a cost of their own.

## Refinement procedure

1. Save a trace. Find the first used product that differs from concrete multiplication on the actual operands, including their sign and latency. If it is outside the proposed slice, keep it unconstrained and repair the fit check.
2. If the product is allowed by the interval but impossible for the operands, tighten the corresponding step or add an independently checked lemma for the discarded carry. A result-only constraint would hide the failure.
3. If all products match, replay the control, table reads and remaining abstraction boundaries on the concrete producer. Compare first divergence. A legal full replay is evidence of a design or specification issue.
4. Track the number of remaining spurious traces, added bits, memory and elapsed cost at each refinement. A small reduction in product width can be outweighed by a larger control cone.
5. For a generic SoC, use fixed slices when the interface already supplies a proven range. A pipeline must delay the operands, shift counts and transaction identity together. Account for bubbles, stalls and flushes before the consumption guard.

## Reproduce from the pilot directory

```sh
python3 -B prefix_study.py
iverilog -g2012 -s tb_mul_prefix -o /tmp/prefix-check mul_prefix.sv tb_mul_prefix.sv
vvp /tmp/prefix-check
```

The [small exhaustive regression](../evidence/prefix_test.txt) checks all 98,304 combinations of 6-bit and 5-bit operands, signedness and valid slice locations at K=3. In 39,262 fitting cases it also rejects an intentionally incorrect zero/nonzero result. Signed wide RTL still needs its own producer evidence.
