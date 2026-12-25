# 04 · Estimating a proof across an SoC

**Start with one guarantee and its immediate assumptions.** The worked ledger has 26 claims. The multiplier pilot depends on just seven other claims, six directly. A reviewer can read one short card, then open a provider's card only where needed. An engineer or an AI can work on that interface without loading unrelated RTL.

From the pilot directory, using Python 3.9 or later, run

```sh
python3 proof_ledger.py --goal pilot --card
python3 proof_ledger.py --goal cuts --card
python3 proof_ledger.py --goal flow
python3 proof_ledger.py --goal progress --strict
python3 proof_ledger.py --self-test
```

[Recorded output](../evidence/ledger.txt) shows all five sample goals blocked for integration review. This includes items awaiting evidence review. No Jasper job ran here. Paths in [the ledger](../soc_contracts.tsv) refer to this pilot or to `zeta-formal/zeta` at `0fc13b0c`. Owner names are suggested roles.

## Three routes to the same fixed input

Z64, N=42, M=2, Q16.16 raw sigma `0x8001` and t `0xe227d`. Each route needs matching ROM contents and independent review of the analytic certificate. The Arb enclosure alone says nothing about an RTL execution.

| Goal | Evidence and remaining work |
|---|---|
| `reset` | `neighbor` lines 83–309 report request association, ROM range, legality and uniqueness proven. `cp_offline_result` was covered with upper bound 2669. Completion, flags, normalization, enclosure and exclusion were undetermined. A witness establishes possibility. |
| `suffix` | The snapshot pins 280 state signals. Prove every relevant reset execution reaches the boundary with matching history and no earlier result. If the boundary is weakened, reprove the suffix. |
| `pilot` | Check the guarded model's hit, timing and numerical assertions. Separately justify every product implication against concrete hardware, including signed widths, pipeline alignment and valid signals. Python integer products are a trust dependency. A matching Verilator trace is useful for debugging. |

## Two integration risks found in the RTL contracts

* **Circular reasoning.** Under `formal/em_compositional/`, `ctrl/em_ctrl_checker.sv` lines 142–174 assume completions only while busy and assert launches only while idle. `units/em_unit_contract.sv` lines 25–53 use the reverse contract. Keep both local implications. At integration, prove common reset and the joint invariant by induction, with no mutually assumed same-cycle conclusions. Also check the host excludes N=2^24−1 as required by `dataflow/em_dataflow.sv` lines 374–379. The compositional README records local controller and unit results at lines 1447–1449. The reported `ap_df_lockstep` induction covers abstract dataflow under those contracts. Arithmetic accuracy remains separate.
* **Progress.** The unit checker enables response deadlines of five cycles for multiply and three for add. Lines 116–120 leave the expected 43-cycle npow bound disabled. Establish that deadline independently, cover `cp_done_computed`, and bound producer stalls for all required beats before deriving a top-level deadline. A no-stray-completion property permits permanent silence.

## Using this on a larger design

Give each local implication one owner and a stable scope ID. Record all prerequisites as `claim@scope` pairs. Freeze RTL, parameters, clocks, reset, X semantics, ROMs, cut points, assumptions and cover IDs in the evidence packet. A changed scope requires checking every consumer. Verify manually that each guarantee implies the consuming assumption with matching timing and polarity.

Only `reviewed` with a matching `file#sha256` packet and a covered or inapplicable cover can clear the local check. The digest verifies packet bytes. Humans own scope identities, completeness and semantics. Historical reports and granted assumptions stay visible. Missing covers mean the ledger lacks applicable evidence. Even a clear ledger only requests integration review.

The checker validates dependencies globally and reads evidence only for the selected goal's prerequisites and the goal itself. `--strict` returns 1 for blocked work. Invalid input or a broken graph returns 2. Start independent leaf checks in parallel. Estimate elapsed time from measured per-block runs on the longest dependency path, then account for memory limits, queues and retries. Keep unresolved jobs as lower bounds on effort spent. Claim counts alone cannot predict solver time.
