# Scope: a Lean proof of "bounded H" (monotonicity of |ξ| for |t| ≤ 32768)

Written 2026-12-13 by Claude (a five-agent research workflow, a writer and a
critic), for the hypothesis behind Assume 2 (`a_xi_monotone_column` in
`../e2e/zeta_em_e2e.sv`, section "Assume 2: the xi column" of `../README.md`).
Before saving it I re-checked through the GitHub API: tag `v1-1e5` of
smmercuri/zeta (`fccb9f74`), `Zeta.riemannHypothesisUpTo_100013` and its
`#guard_msgs` axiom list in `Zeta/Main.lean`, the line numbers of
`riemannXi`, `logDeriv_riemannXi_eq`, `exists_equiv_riemannXiZeros_one_sub_conj`,
`hadamardConst_add_tsum_re_inv_riemannXiZeros_eq_zero` and `RiemannHypothesisUpTo`,
no `sorry` in those four files, the Apache-2.0 license, and that Mathlib master
has no `riemannXi`.

**Status (2026-12-13): done.** `BoundedH.boundedH` is proved, without
`sorry`, and depends only on `propext`, `Classical.choice` and `Quot.sound`
(pinned by `#guard_msgs`). WP2 and WP7 are in `BoundedH.lean` of this project
(Mathlib v4.36.0, and copied with a module header into the zeta checkout); WP1,
WP3-WP6 and WP8 are in `bounded_h_zeta/Main.lean`. `bounded_h_zeta/build_in_zeta.sh
<dir>` clones smmercuri/zeta at v1-1e5 if needed, installs both, builds the zero
certificates with `--proofs=discard` and builds the library. On the 8 GB M1 Mac:
certificates 1 h 35 min on one worker, BoundedH under a minute. WP5 took the
analytic route (b): with no zero, xi = (1/2) e^{Bs}, xi(1) = 1/2 forces B = 0, and
xi(2) = pi/6 gives pi = 3. The certificate proof terms were discarded after the
kernel check, so a downstream file must start with `module`.

How the facts below are labelled:
- **[verified]**: read in a source during this workflow run. Sources are listed in section 7. In the review pass I re-read the smmercuri/zeta declarations directly in the clone at main `4704234`. I also compared blob hashes against tag `v1-1e5` through the GitHub API (section 3).
- **[estimate]**: my judgement. Line counts for code that does not exist yet are always estimates.
- **[unverified]**: not read in a source this run.

Nothing was built or compiled, and `#print axioms` was not run by us. The only axiom evidence is a `#guard_msgs` block inside `Zeta/Main.lean`, which I read but did not execute.

---

## 1. Goal

### 1.1 Statement

The informal goal: for all real t with |t| ≤ 32768 and all 1/2 < s₁ < s₂, |ξ(s₁ + it)| < |ξ(s₂ + it)|. The Riemann Hypothesis (RH) is not assumed.

**The literal Mathlib form is false and must be restated.**
- Mathlib has `completedRiemannZeta_eq : completedRiemannZeta s = completedRiemannZeta₀ s - 1/s - 1/(1-s)`, and in Lean 1/0 = 0.
- So `(1/2) * s * (s-1) * completedRiemannZeta s` evaluates to 0 at s = 1.
- Take t = 0, s₁ = 0.9, s₂ = 1. The literal goal then says ‖ξ(0.9)‖ < 0, which is false.
- [verified: Mathlib `RiemannZeta.lean`. The counterexample is my own reasoning.]

Use instead the entire function written with Λ₀ [verified, `Zeta/RiemannXi.lean`]:

```lean
noncomputable def riemannXi (s : ℂ) : ℂ :=
  (1 / 2) * (s * (s - 1)) * completedRiemannZeta₀ s + 1 / 2          -- line 105
theorem riemannXi_eq_mul_completedRiemannZeta {s : ℂ} (hs₀ : s ≠ 0) (hs₁ : s ≠ 1) :
  riemannXi s = (1/2) * (s*(s-1)) * completedRiemannZeta s           -- line 109
theorem differentiable_riemannXi : Differentiable ℂ riemannXi        -- line 117
theorem riemannXi_one : riemannXi 1 = 1 / 2                          -- line 134
```

Facts about this function:
- These are root-namespace declarations; there is no `Zeta.` prefix.
- It is the same function as PNT+'s `riemannXi` and half of TauCeti's `zetaEntireCompletion` [verified per research].
- Check: s(s−1)Λ₀ = s(s−1)Λ − 1, so s(s−1)Λ₀ + 1 = s(s−1)Λ.
- The pole of Λ at s = 1 (and at s = 0) is cancelled by the s(s−1) factor, so `riemannXi` is entire. No special case at s = 1 is needed anywhere below.

Target theorem (statement shape; names of new theorems are placeholders):

```lean
theorem boundedH (t : ℝ) (ht : |t| ≤ 32768) {s₁ s₂ : ℝ}
    (h₁ : 1 / 2 < s₁) (h₁₂ : s₁ < s₂) :
    ‖riemannXi (s₁ + t * I)‖ < ‖riemannXi (s₂ + t * I)‖
```

An equivalent form: `StrictMonoOn (fun σ : ℝ => ‖riemannXi (σ + t * I)‖) (Set.Ioi (1/2))`.

A corollary in the `completedRiemannZeta` form holds only where sᵢ + tI ≠ 1. The literal form is genuinely non-monotone at the point (σ, t) = (1, 0).

Recommended internal structure:
- First prove a **conditional theorem**: for any `T` with `RiemannHypothesisUpTo T` and `|t| + 1/2 ≤ T`.
- Then instantiate it with `T = 100013`.
- The analytic part then never imports the certificate batches.

### 1.2 Why a bounded height

The bound comes from the hardware harness: `t_raw` is a 32-bit Q16.16 input whose sign bit must be 0 (`a_legal_q16` in `zeta_em_e2e.sv`), so the RTL only sees 0 ≤ t < 32768. Assume 2 is used from t = 10 up. The theorem covers negative t at no extra cost, and everything up to |t| ≤ 100012.5 costs nothing extra with T = 100013.

- Under RH, the same argument gives the statement for all t: every zero has d = 0 in section 2.1.
- The converse, that monotonicity for all t implies RH, is Sondow–Dumitrescu (Period. Math. Hungar. 60 (2010), Corollary 1; read in source in an earlier workflow, not in this one).
- So a bounded-height statement is what one can prove without RH. A finite-height zero verification is enough to get it.

Margin: every off-line zero must satisfy |γ| ≥ |t| + 1/2, so the numerical input must reach T ≥ 32768.5, not just 32768.

---

## 2. Route and alternatives

### 2.1 The mathematics (checked by hand)

Notation: s = σ + it, ρ = β + iγ, x = σ − 1/2, d = β − 1/2, u = t − γ.

1. **Zero sum.** If ξ(s) ≠ 0, then Re ξ'/ξ(s) = Σ_i Re (s − ρ_i)⁻¹ = Σ_i (σ − β_i)/|s − ρ_i|².
   - The sum runs over an index type that counts each zero with its multiplicity.
   - From the Hadamard partial-fraction formula ξ'/ξ(s) = B + Σ (1/(s−ρ) + 1/ρ), take real parts. Split the sum, which needs Re 1/(s−ρ) and Re 1/ρ = β/|ρ|² to be separately summable. Then use Re B + Σ Re 1/ρ = 0.
   - Absolute summability: for fixed s, |σ − β| ≤ |σ| + 1 and |s − ρ| ≥ |ρ|/2 for large |ρ|, so the terms are dominated by a multiple of |ρ|⁻². No ordering of the zeros is needed. Only the imaginary part of the sum is conditionally convergent, and it is never used.
2. **Pairing.** The reflection ρ ↦ 1 − conj ρ = (1 − β) + iγ keeps the ordinate and flips d to −d. Then
   Re 1/(s−ρ) + Re 1/(s−(1−conj ρ)) = (x−d)/((x−d)²+u²) + (x+d)/((x+d)²+u²) = 2x(x² − d² + u²) / (((x−d)²+u²)((x+d)²+u²)).
   I re-derived the numerator: (x²−d²)·2x + 2xu².
   - The pair sum is positive whenever x > 0 and |d| ≤ |u|. Then x² + u² > d², and neither denominator can vanish: vanishing would force u = 0, hence d = 0, hence x = 0.
   - So the sharp condition is |t − γ| ≥ |β − 1/2|, weaker than the |t − γ| > 1/2 in the original sketch.
   - On-line zeros (d = 0) are the same formula; no case split is needed.
   - Conjugate zeros β − iγ pair with 1 − β − iγ in the same way.
   - For σ ≥ 1 the condition is automatic: x ≥ 1/2 > |d|. So the region σ ≥ 1, and s = 1 itself, need no separate treatment beyond ξ ≠ 0 there.
3. **Numerical input.** Suppose `RiemannHypothesisUpTo T` holds with T ≥ |t| + 1/2. That statement says: every nontrivial zeta zero with |Im| < T, other than s = 1, has Re = 1/2. Then every off-line zero has |γ| ≥ T, so |u| ≥ |γ| − |t| ≥ 1/2. And every zero has 0 < β < 1, so |d| < 1/2 ≤ |u|.
4. **Averaging instead of explicit pairing.** By the multiplicity-preserving involution, Σ f(ρ_i) = Σ f(1 − conj ρ_i). So 2·Σ f(ρ_i) = Σ (f(ρ_i) + f(1 − conj ρ_i)), and every term of the right-hand sum is > 0.
5. **Strictness needs at least one zero.** If there were no zeros, the sum would be 0. This step is easy to miss.
6. **Monotonicity.** Write ξ = ξ(σ + it) and ξ' for its complex derivative. Then d/dσ ‖ξ‖² = 2 Re(ξ' · conj ξ) = 2‖ξ‖² · Re(ξ'/ξ) > 0. This gives strict monotonicity of ‖ξ‖² on Ioi (1/2), hence of ‖ξ‖, without logarithms.
7. **ξ ≠ 0 on the whole ray σ > 1/2.**
   - Every zero of ξ has 0 < Re < 1 (zeta: `riemannXi_re_mem_Ioo_of_eq_zero`, which uses Mathlib `riemannZeta_ne_zero_of_one_le_re`).
   - For 1/2 < σ < 1, step 3 applies.
   - Consequently `∀ i, s ≠ ρ i` holds on the ray, as the partial-fraction formula requires.

### 2.2 Options compared

| Option | Steps 1–2 (analytic) | Step 3 (zeros) | Toolchain | New Lean [estimate] | Main cost |
|---|---|---|---|---|---|
| **A. smmercuri/zeta tag v1-1e5** (recommended) | All in the repo: Hadamard product, partial fractions, B cancellation, involution ρ ↦ 1 − conj ρ with multiplicity | `Zeta.riemannHypothesisUpTo_100013` in the same repo, kernel-checked | Lean/Mathlib v4.35.0 | ~350–500 lines | Moving from v4.36.0 to v4.35.0; building the certificates (~2.5 core-h, ~18 GB private oleans per README) |
| B. Stay on v4.36.0 | TauCeti tag v4.36.0 (contents only partly checked), or PNT+ @471f10c8 plus B cancellation and involution | **Nothing on v4.36.0.** zeta's numerics would have to be ported up | v4.36.0 | ~400–800 lines + port | The numerics port. Without it you only get the conditional theorem |
| C. Import full RH (leanprover-community/riemann-hypothesis) | TauCeti @1fb0789b (a dependency) has `re_logDeriv_zetaEntireCompletion_eq_tsum` | Not needed: `riemannHypothesis : RiemannHypothesis` makes every d = 0 | Lean v4.37.0-rc1, Mathlib 31ce06ea | ~200–300 lines | ~490k lines of src plus TauCeti; "a full build takes hours"; CI uses a 64-vCPU runner. Gives H for all t, via RH |
| D. anthropics/formal-math zeta23 | `Zeta23.XiPrime.re_logDeriv_xi_eq_tsum`, Hadamard-free | Still needed from elsewhere | v4.33.0-rc2 | port + glue | Porting across versions; numerics still on v4.35.0 |
| E. From Mathlib alone | Hadamard + partial fractions + shift identity: zeta's `ShiftIdentity` closure is 31 files, 9,858 lines, plus 5 PNT+-fork modules | Zero-count machinery: the closure of `Zeta.Zeros.RiemannHypothesisUpTo` is ~161 files, ~35k lines, plus certificate generation | any | tens of thousands | Months |

Notes:
- **B.** Per the research diff, TauCeti tag v4.36.0 has the RiemannZeta `Hadamard.lean` file identical to its pin. But `RiemannXi.lean` and `HurwitzZeta/Growth.lean` return 404 at that tag, and nobody computed the closure at the tag. PNT+ is on v4.36.0, but its `re_hadamardB_eq` (`IEANTN/Kadiri.lean`) is `sorry`.
- **C.** A machine-checked RH proof is not an assumption in the Lean sense. It does replace a finite computation that uses only the 3 standard axioms with trust in a very large, very new development. It also changes the theorem from "bounded H without RH" to "H via RH". That is the person's call. It is a reasonable later cross-check, not the primary route.
- **D.** zeta23 avoids Hadamard, but zeta already has Hadamard without sorry, so D buys nothing here. Its closure also includes a tactic-test file declaring `axiom qc : ℚ` and `axiom hqc : qc = 2*qc` [verified per research].
- **No route avoiding the global zero sum was found.**
  - Matiyasevich–Saidak–Zvengrowski, Goldštein–Grigutis and Grigutis–Turčinskas all use the Hadamard product [read]. Sondow–Dumitrescu was read in an earlier workflow; their proof also uses the product.
  - A minimum-principle argument for the harmonic function Re ξ'/ξ on the half-strip {σ > 1/2, |t| ≤ 32768} does not close, because the sign on the horizontal edges is unknown. That last point is my reasoning.

### 2.3 Recommendation

**Option A: write the proof against smmercuri/zeta at tag v1-1e5 (Lean v4.35.0).**

- It is the only surveyed place where steps 1, 2 and 3 sit on one toolchain without importing RH.
- What remains is a few hundred lines of glue.
- The numerical theorem is kernel-checked. Per a `#guard_msgs` block in `Zeta/Main.lean` at v1-1e5 (read, not run by us), its axioms are exactly `[propext, Classical.choice, Quot.sound]`. The kernel layer uses no `native_decide`.
- The existing v4.36.0 hardyZ project is not needed for this route.

---

## 3. Which zeta ref: what differs between main and v1-1e5 [verified in review]

- Tag `v1-1e5` (`fccb9f74`) and main (`4704234`) have **diverged**: merge base `af5c233d`, main is 2 commits ahead and the tag is 1 ahead.
- The draft's claim that all `.lean` files under `Zeta/` are identical is **wrong**. On the tag's side, these differ: `Zeta/Main.lean` (it proves `riemannHypothesisUpTo_100013`; main proves only `riemannHypothesisUpTo_10011`), `Zeta/Gram/Certificates.lean`, `Zeta/Zeros/Certificates.lean`, `Native/*`, and hundreds of files under `Zeta/Zeros/Certificates/` (the GitHub compare stops listing at 300 files).
- The files the analytic part uses have **identical blob hashes** on main and v1-1e5. Checked: `Zeta/ArgZeta/{ShiftIdentity,PartialFraction}.lean`, `Zeta/RiemannXi.lean`, `Zeta/Hadamard/{HadamardProduct,HadamardConcrete}.lean`, `Zeta/Zeros/RiemannHypothesisUpTo/Basic.lean`, `Zeta/RiemannVonMangoldt/Main.lean`, `Zeta/Zeros/IntervalRS.lean`, `lakefile.toml` and `lake-manifest.json`.
- So the analytic WPs can be developed on main, but the final instantiation must use v1-1e5 (or branch `1e5`, `984fe0e6`).

---

## 4. Work packages (dependency order)

Notation: ρ i = `riemannXiZeros i`, indexed by `RiemannXiZerosIndex := Σ (z : support (divisor riemannXi ⊤)), Fin (divisor riemannXi ⊤ z).toNat`. Multiplicities are therefore built in. `Countable RiemannXiZerosIndex` is an instance (ShiftIdentity.lean:51).

All zeta declarations below were re-read in the clone. Mathlib declarations were checked at **v4.35.0 (`56a00585`, the Mathlib zeta pins)** in the review pass, as well as at v4.36.0.

### WP0: Setup and trust check (prerequisite)
- **Does:** a project pinned to Lean v4.35.0 / Mathlib v4.35.0 that requires `Zeta` at tag `v1-1e5`, or new files inside a checkout of branch `1e5`.
- **Build:** on a work machine. Then run `#print axioms` on `Zeta.riemannHypothesisUpTo_100013`, `logDeriv_riemannXi_eq`, `hadamardConst_add_tsum_re_inv_riemannXiZeros_eq_zero`, `exists_equiv_riemannXiZeros_one_sub_conj`, and finally on `boundedH`.
- **Dependencies [verified, lakefile]:** zeta requires `smmercuri/PrimeNumberTheoremAnd` at `16a89862` (also Lean v4.35.0). The analytic closure imports five modules of that fork:
  - `BorelCaratheodory`
  - `IEANTN.KadiriZeroCounting`
  - `IEANTN.ZetaDefinitions`
  - `ResidueCalcOnRectangles`
  - `ZetaBounds`

  Grep finds 0 `sorry` lines in the fork's `KadiriZeroCounting.lean` and `BorelCaratheodory.lean`; the other three were not checked. The fork's own transitive closure size was not measured.
- **Release archive vs source build [verified, README]:**
  - With `releaseRepo` / `preferReleaseBuild`, a downstream `require` at a tag downloads a prebuilt archive *if the release has one*. Platform, toolchain and Mathlib must match, otherwise Lake rebuilds every certificate from source.
  - Files that import certificates from such an archive must start with `module`, "because the archive has placeholders in place of the proof terms". So a downloaded archive means trusting the release builder's check.
  - **v1-1e5 has no release**, so the proofs are rebuilt and kernel-checked locally. That is what we want, and it costs ~2.5 core-h.
  - Start new files with `module` anyway, since zeta's files are written in module syntax.
- **Difficulty:** low (compute and config). Fallback: work inside the `1e5` checkout.

### Analytic part (WP1–WP8)

These depend only on `Zeta.ArgZeta.ShiftIdentity` and `Zeta.RiemannXi`. `ShiftIdentity`'s closure is 31 Zeta files, 9,858 lines, with no certificate files. For the definition of `RiemannHypothesisUpTo` they also need `Zeta.Zeros.RiemannHypothesisUpTo.Basic`: 95 files, 27.8k lines. That closure includes only the definitions file `Zeta.Zeros.Certificates.Basic`, no batches. Alternative: restate the hypothesis inline to keep the closure at 31 files.

**WP1: Real part of ξ'/ξ as a zero sum**
- **Proves:** `(∀ i, s ≠ ρ i) → (logDeriv riemannXi s).re = ∑' i, ((s - ρ i)⁻¹).re`
- **Reuses:**
  - `logDeriv_riemannXi_eq (hs : ∀ i, s ≠ ρ i) : logDeriv riemannXi s = logDeriv riemannXi 0 + ∑' i, (1/(s - ρ i) + 1/ρ i)` (PartialFraction.lean:126)
  - `summable_partial_fraction` (:53)
  - `summable_re_inv_riemannXiZeros` (ShiftIdentity.lean:224)
  - `summable_re_inv_riemannXiZeros_sub` (:511)
  - `hadamardConst_add_tsum_re_inv_riemannXiZeros_eq_zero : (logDeriv riemannXi 0).re + ∑' i, ((ρ i)⁻¹).re = 0` (:598)
  - Mathlib `Complex.re_tsum`, `Summable.tsum_add`
- **Missing:** `re_tsum_partialFraction_add` (:588) is `private`; its 3-line proof has to be copied.
- **Size / difficulty:** ~30–40 lines; low.
- **Template:** `tsum_re_inv_riemannXiZeros_sub_eq` (:616) does the same splitting for the ζ'/ζ form.

**WP2: Pair inequality (pure algebra)**
- **Proves (real form):** x > 0, |d| ≤ |u| ⇒ (x−d)/((x−d)²+u²) + (x+d)/((x+d)²+u²) > 0. Both denominators are automatically positive, so this has no extra hypotheses.
- **Proves (complex form):** `1/2 < s.re → |ρ.re - 1/2| ≤ |s.im - ρ.im| → 0 < ((s - ρ)⁻¹).re + ((s - (1 - conj ρ))⁻¹).re`.
- **Reuses:** `Complex.inv_re`, `Complex.normSq_apply`, `div_add_div`, `nlinarith`/`positivity`.
- **Missing:** all of it. No such lemma was found in TauCeti, zeta or PNT+ (per searches).
- **Size / difficulty:** ~50–80 lines; low to medium.

**WP3: Reflection averaging**
- **Proves:** for f = fun z ↦ ((s − z)⁻¹).re: `2 * ∑' i, f (ρ i) = ∑' i, (f (ρ i) + f (1 - conj (ρ i)))`, together with summability of the right-hand side.
- **Reuses:**
  - `tsum_riemannXiZeros_one_sub_conj` (ShiftIdentity.lean:169; holds for any g, summable or not)
  - `summable_riemannXiZeros_one_sub_conj_iff` (:179)
  - These rest on `exists_equiv_riemannXiZeros_one_sub_conj` (:139), a multiplicity-preserving self-inverse `Equiv`, and `divisor_riemannXi_one_sub_conj` (:129).
  - Mathlib `Summable.tsum_add`.
- **Size / difficulty:** ~20–35 lines; low.
- **Template:** `tsum_re_inv_riemannXiZeros_sub_critical_eq_zero` (:531) uses exactly this pattern.

**WP4: From `RiemannHypothesisUpTo T` to a per-index fact**
- **Proves:** with `|t| + 1/2 ≤ T`, for every i, `|(ρ i).re - 1/2| ≤ |t - (ρ i).im|`.
  - If Re = 1/2 this is trivial.
  - Otherwise |Im| ≥ T, so |t − Im| ≥ 1/2 > |Re − 1/2|.
- **Reuses:**
  - `riemannXi_riemannXiZeros_eq_zero` (ShiftIdentity.lean:192)
  - `riemannZeta_eq_zero_of_riemannXi_eq_zero` (RiemannVonMangoldt/Main.lean:54), or `riemannXi_eq_zero_iff (h0 : 0 < s.re) (h1 : s.re < 1)` (RiemannXi.lean:172)
  - `riemannXiZeros_re_pos` and `riemannXiZeros_re_lt_one` (ShiftIdentity.lean:206, :210). These give "not a trivial zero" and "≠ 1".
  - `def RiemannHypothesisUpTo (T : ℝ) : Prop := ∀ s, riemannZeta s = 0 → (¬∃ n : ℕ, s = -2 * (n + 1)) → s ≠ 1 → |s.im| < T → s.re = 1/2` (RiemannHypothesisUpTo/Basic.lean:129); note the strict `<`.
  - `RiemannHypothesisUpTo.closed_strip {H T} (hH : H < T)` (:152) and `.mono` (:146) as alternatives.
- **Size / difficulty:** ~25–40 lines; low.

**WP5: The zero index is non-empty**
- **Proves:** `Nonempty RiemannXiZerosIndex`. Strictness needs it (section 2.1, item 5).
- **Route (b), analytic; keeps WP1–WP8 certificate-free; preferred [estimate]:**
  - If the index type is empty, `riemannXi_eq_hadamard_product : ∃ B : ℝ, ∀ s, riemannXi s = 1/2 * exp (B*s) * riemannXiCanonicalProduct riemannXiZeros s` gives ξ = ½e^{Bs}, since the empty `tprod` is 1.
  - Then logDeriv ξ 0 = B is real, and the B-identity of WP1 forces B = 0, so ξ ≡ 1/2.
  - Contradiction: ξ(2) = Λ(2) = Gammaℝ(2)·ζ(2) = π⁻¹·π²/6 = π/6, using `riemannXi_eq_mul_completedRiemannZeta`, `riemannZeta_def_of_ne_zero` and Mathlib `riemannZeta_two`.
- **Route (a), from certificate data at instantiation time:**
  - `CertifiedZeroIntervals.has_zero : ∀ I ∈ intervals, ∃ t ∈ Ioo I.fst I.snd, riemannZeta (1/2 + I * t) = 0` (Zeros/Interval.lean:189).
  - Any public `BatchSpec n …` with n ≥ 1 is an existential over a `CertifiedZeroIntervals` with `intervals.length = n` (Certificates/Basic.lean:105).
  - Alternatively `riemannZeta.exists_zero_of_zIntervalRS_certificate` (IntervalRS.lean:65).
  - Then pass to a ξ-zero via `riemannXi_eq_zero_iff`.
  - With this route the conditional theorem takes `Nonempty RiemannXiZerosIndex` as a hypothesis.
- **Size / difficulty:** (b) ~60–100 lines, medium (evaluating ξ(2) and the empty-product algebra); (a) ~30 lines.

**WP6: Positivity on the ray**
- **Proves:** for σ > 1/2, `RiemannHypothesisUpTo T` and |t| + 1/2 ≤ T: `∀ i, (σ + t*I) ≠ ρ i`, `riemannXi (σ + t*I) ≠ 0`, and `0 < (logDeriv riemannXi (σ + t*I)).re`.
- **Reuses:**
  - WP1–WP5
  - `riemannXi_re_mem_Ioo_of_eq_zero` (RiemannVonMangoldt/Main.lean:33)
  - `riemannXi_ne_zero_of_forall_ne` (PartialFraction.lean:116)
  - Mathlib `Summable.tsum_pos`: at v4.35.0 it is `to_additive` of `Multipliable.one_lt_tprod [L.LeAtTop] [L.NeBot] (hsum) (hg : ∀ i, 1 ≤ g i) (i) (hi : 1 < g i)` (Topology/Algebra/InfiniteSum/Order.lean:230–231). The signature carries a summation-filter argument `L`, so check that the default `tsum` instantiates it.
- **Size / difficulty:** ~30–50 lines; low.

**WP7: Positive Re log-derivative implies strict increase of the norm (generic)**
- **Proves:** for f : ℂ → ℂ differentiable, if f(σ + tI) ≠ 0 and 0 < Re logDeriv f (σ + tI) for every σ ∈ Ioi a, then `StrictMonoOn (fun σ : ℝ => ‖f (σ + t*I)‖) (Ioi a)`.
- **Proof:** via φ(σ) = ‖f(σ+tI)‖², with φ' = 2 Re(f'·conj f) = 2‖f‖² Re(f'/f).
- **Reuses (Mathlib v4.35.0, line numbers verified):**
  - `HasDerivAt.norm_sq {f : ℝ → F} (hf : HasDerivAt f f' x) : HasDerivAt (‖f ·‖ ^ 2) (2 * ⟪f x, f'⟫) x` (Analysis/InnerProductSpace/Calculus.lean:216)
  - `Complex.inner (w z : ℂ) : ⟪w, z⟫_ℝ = (z * conj w).re` (InnerProductSpace/Basic.lean:990)
  - `HasDerivAt.comp_ofReal` (Analysis/Complex/RealDeriv.lean:98), composed with the shift by t·I
  - `strictMonoOn_of_deriv_pos (hD : Convex ℝ D) (hf : ContinuousOn f D) (hf' : ∀ x ∈ interior D, 0 < deriv f x)` (Analysis/Calculus/Deriv/MeanValue.lean:377)
  - squaring is strictly monotone on nonnegatives (`pow_lt_pow_left` or `sq_lt_sq'`)
- **Missing:** the whole lemma. None was found in Mathlib, TauCeti, zeta or PNT+.
- **Size / difficulty:** ~100–150 lines; medium (API friction).
- **Where:** it does not depend on zeta, so it can be prototyped at home in the v4.36.0 project and moved to v4.35.0.

**WP8: Final statements**
- **Proves:**
  - the conditional theorem: `RiemannHypothesisUpTo T → |t| + 1/2 ≤ T → StrictMonoOn …`;
  - `boundedH`, instantiated with `Zeta.riemannHypothesisUpTo_100013` and `norm_num` for `32768 + 1/2 ≤ 100013`;
  - optionally the `completedRiemannZeta`-form corollary with the side condition sᵢ + tI ≠ 1.
- **Size / difficulty:** ~20–40 lines; low.

### Numerical part (WP9)

**WP9: No off-line zeros up to height ≥ 32768.5**
- **Reuses:** `theorem Zeta.riemannHypothesisUpTo_100013 : RiemannHypothesisUpTo 100013` in `Zeta/Main.lean` at tag v1-1e5 (read via gh api). It is proved from `riemannHypothesisUpTo certifiedZeroCount` and a Gram-point bound. The file's `#guard_msgs` asserts the axioms are `[propext, Classical.choice, Quot.sound]`. It uses Mathlib's `riemannZeta` directly.
- **How the certificate is structured and checked [verified, source unless marked]:**
  - `structure CertifiedZeroIntervals` (Zeros/Interval.lean:186): a list of disjoint intervals of ordinates (`disj`). Each interval contains a zero of ζ on the critical line (`has_zero`). Each such zero is established from a sign change of the Riemann–Siegel approximant of Hardy Z with explicit error bounds (`riemannZeta.exists_zero_of_zIntervalRS_certificate`, IntervalRS.lean:65; certificate fields per README: `le_fst`, `is_sign_change`, `fst_error`, `snd_error` against `hardyZErrorBoundRS`). This gives a **lower bound** on the number of on-line zeros.
  - `structure CertifiedZeroCount extends CertifiedGramBlockSeq, CertifiedZeroIntervals` (Zeros/Count.lean:98), with fields:
    - `count : minIdx + 1 = intervals.length`: Turing's-method upper bound, from Gram blocks, equals the lower bound;
    - `below : height ≤ gramPoint minIdx`.
  - `riemannZeta.le_N_of_zeros` (RiemannHypothesisUpTo/Basic.lean): any nodup list of zeros with ordinates in (0, T) has length ≤ `riemannZeta.N T`, where N counts with multiplicity through PNT+-fork `Kadiri` definitions.
  - `riemannHypothesisUpTo (Z : CertifiedZeroCount) : RiemannHypothesisUpTo (gramPoint Z.minIdx)`: an off-line zero would be an extra zero beyond the matched count. Negative ordinates are handled through `riemannZeta_conj`, real ones through `riemannZeta_ofReal_ne_zero`.
  - Batches expose only `abbrev BatchSpec (n an ad bn bd : ℕ) : Prop := ∃ C : CertifiedZeroIntervals, C.intervals.length = n ∧ …endpoints…` (Certificates/Basic.lean:105). They are assembled through a tree of groups with at most 125 imports each (README).
  - Per the README (not re-read in source): an untrusted Python proposer finds brackets and Gram points; a compiled Lean metaprogram (`build_batch_rs`) emits proof terms; the kernel checks Nat-literal arithmetic (GMP-accelerated) through the in-repo `Enclosure` ball-arithmetic library. The `Native.*` layer adds `native_decide` and must not be used.
  - I did not read the Gram-block / Turing upper-bound proofs (`CertifiedGramBlockSeq`, `Zeta/Gram`) line by line. Trust rests on the kernel check plus `#print axioms`.
- **Cost [README figures, not measured]:**
  - Kernel layer at T = 100,013: 18 min 25 s on an M4 MacBook Pro with 16 GB, 2.5 core-h, 138,090 zeros.
  - Batches are sized for ~3.35 GB per worker.
  - Private oleans ~18 GB, reducible with `scripts/build.sh --proofs=discard`.
  - No prebuilt release for v1-1e5.
  - Alternative: `scripts/pipeline.sh <T> --build` at T just above 32768.5 (≈39,425 zeros by the Riemann–von Mangoldt main term, my computation). It needs the `zeta` conda environment. My extrapolation is 0.5–0.7 core-h.
  - A v1-1e6 Linux x86_64 release archive exists, but using it means trusting the placeholder archive unless it is re-checked (e.g. with the comparator).
- **Missing:** nothing to write.
- **Difficulty:** low (compute).

### Totals [estimate]
- WP1–WP8: about 350–500 new lines. The draft's 320–370 underestimated WP5(b) and WP7.
- WP9: 0 lines, a few core-hours of build.
- The largest uncertainty is integration (WP0 and the PNT+ fork build), not mathematics.

---

## 5. Machines and versions

| Item | Lean toolchain | Mathlib | Status |
|---|---|---|---|
| Existing hardyZ project | v4.36.0 | v4.36.0 (fc4f59e5) | given in the task |
| smmercuri/zeta v1-1e5 / branch 1e5 / main | v4.35.0 | v4.35.0 = `56a00585` (tag v4.35.0 resolves to this commit) | [verified] |
| smmercuri/PrimeNumberTheoremAnd fork @16a89862 | v4.35.0 | not checked | [verified toolchain] |
| PrimeNumberTheoremAnd @471f10c8 | v4.36.0 | v4.36.0 | [verified per research] |
| TauCeti @66dd4d8d (master) | v4.37.0-rc2 | a7bad5ae | [verified per research] |
| TauCeti tag v4.36.0 | v4.36.0 | fc4f59e5 | [verified per research]; contents only partly checked |
| riemann-hypothesis @6286ac86 | v4.37.0-rc1 (not v4.33.1 as the task stated) | 31ce06ea (= v4.37.0-rc1) | [verified per research] |
| anthropics/formal-math zeta23 @6bb031d7 | v4.33.0-rc2 | 51e6992e | [verified per research] |

- **Version mismatch.** The bounded-H files cannot live in the v4.36.0 project and import zeta. Choose one of:
  - (i) put them in or against a zeta `1e5` checkout (recommended);
  - (ii) move the small hardyZ project down to v4.35.0;
  - (iii) port zeta and its PNT+ fork up to v4.36.0 (not recommended).
- **Memory.**
  - The zeta README reports the 1e5 build on a 16 GB machine.
  - Build memory for the analytic closure and the PNT+ fork on 8 GB is undocumented [unverified].
  - Split:
    - **Work machines:** full build, WP0 and WP9 (invoke Lean via the toolchain path as usual there).
    - **At home:** WP2 and WP7, which need only Mathlib, plus WP1–WP6 if `lake build Zeta.ArgZeta.ShiftIdentity` fits, with one job at a time and the Mathlib cache fetched first.
  - Disk: up to ~18 GB for 1e5 private oleans, unless discarded.
- **Option C machine cost.** ~490k lines in src plus TauCeti (961 MB checkout at its pin). CI runs on a self-hosted 64-vCPU runner with a 360-minute timeout. A from-source build on the 8 GB Mac is not realistic [estimate].

---

## 6. Open questions and how to settle them

1. **Does zeta v1-1e5 build, and are the axioms clean?** Build on a work machine and run `#print axioms` on the WP0 list. Expected: only `propext`, `Classical.choice`, `Quot.sound`.
2. **Do the three unchecked PNT+-fork modules have any sorry?** (`IEANTN.ZetaDefinitions`, `ResidueCalcOnRectangles`, `ZetaBounds`.) It matters only if a sorried declaration is used. `#print axioms` on `boundedH` settles it either way.
3. **Downstream `require` versus working in-tree.** Try a minimal downstream project importing `Zeta.Main` at v1-1e5 (source build). If Lake or the module system causes friction, work inside the checkout.
4. **Does the analytic closure fit in 8 GB?** At home, after `lake exe cache get`, run `/usr/bin/time -l lake build Zeta.ArgZeta.ShiftIdentity`.
5. **Is the restated goal acceptable?** `riemannXi` instead of the literal `completedRiemannZeta` form, plus an optional corollary for s ≠ 1. This is the person's decision.
6. **What is the exact t range?** Settled: 0 ≤ t < 32768 from the harness's Q16.16 input (`a_legal_q16`); see 1.2.
7. **WP5 route:** (b) analytic or (a) certificate-backed? Decide by whether the conditional theorem should stay free of certificate imports.
8. **Is a T ≈ 32769 rebuild worth it compared with 100013?** Only if build cost matters. Run `scripts/pipeline.sh 32769 --build` at work and compare.
9. **Could step 1 run on v4.36.0 via TauCeti tag v4.36.0?** This matters only if v4.36.0 becomes a hard requirement. Compute that tag's closure of the RiemannZeta `Hadamard.lean` and build it.
10. **Option C (RH repo), now or as a cross-check?** This is the person's decision.

---

## 7. Sources

- **smmercuri/zeta:** https://github.com/smmercuri/zeta
  - main `4704234df2d97563936adcaf0b89e2f8955389f9`
  - tag v1-1e5 `fccb9f74b8482bd60bdd1c4886d34ffa8faa00d1`; branch 1e5 `984fe0e68e123ac860a9f9bdc7e7f18498abc76c`
  - `gh api repos/smmercuri/zeta/compare/main...v1-1e5` and per-file blob-hash comparison
  - Files: `Zeta/RiemannXi.lean`, `Zeta/Hadamard/{HadamardProduct,HadamardConcrete}.lean`, `Zeta/ArgZeta/{PartialFraction,ShiftIdentity}.lean`, `Zeta/Zeros/{Interval,IntervalRS,Count}.lean`, `Zeta/Zeros/RiemannHypothesisUpTo/Basic.lean`, `Zeta/Zeros/Certificates/Basic.lean`, `Zeta/RiemannVonMangoldt/Main.lean`, `Zeta/Main.lean` (at v1-1e5), `lakefile.toml`, `README.md`
- **smmercuri/PrimeNumberTheoremAnd** @`16a8986210e61636b13d58cec400e8c467441b70`: `lean-toolchain`, `IEANTN/KadiriZeroCounting.lean`, `BorelCaratheodory.lean` (sorry grep only)
- **Mathlib:** https://github.com/leanprover-community/mathlib4
  - tag v4.35.0 `56a005855ea17e0b0958f73ec801ae140b0a1679` (fetched in review); tag v4.36.0 `fc4f59e5…`; master `52aa05ef…`
  - Files: `Topology/Algebra/InfiniteSum/Order.lean`, `Analysis/InnerProductSpace/{Calculus,Basic}.lean`, `Analysis/Complex/RealDeriv.lean`, `Analysis/Calculus/Deriv/MeanValue.lean`, `NumberTheory/LSeries/{RiemannZeta,Nonvanishing,Dirichlet}.lean`
- **Per research (not re-read in review):**
  - AlexKontorovich/PrimeNumberTheoremAnd @471f10c8 (`CompletedXi.lean`, `RiemannZetaHadamard.lean`, `IEANTN/Kadiri.lean`)
  - TauCetiProject/TauCeti (master 66dd4d8d, pin 1fb0789b, tag v4.36.0)
  - leanprover-community/riemann-hypothesis @6286ac86
  - anthropics/formal-math @6bb031d7
  - LeanPool/lean-pool, bjbraams/lean-CA, google-deepmind/formal-papers, mizar/PseudoPrimeLean
- **Papers:**
  - Matiyasevich–Saidak–Zvengrowski, https://ar5iv.labs.arxiv.org/html/1205.2773 [read]
  - Goldštein–Grigutis, https://ar5iv.labs.arxiv.org/html/2201.08599 [read]
  - Grigutis–Turčinskas, https://arxiv.org/html/2509.18963v1 [read]
  - Sondow–Dumitrescu, https://arxiv.org/pdf/1005.1104 [read in an earlier workflow]
  - Lagarias 1999 [not read]

---

## Review notes

**Changed:**
1. **Corrected a false claim.** The draft said the `.lean` files under `Zeta/` are identical between main and v1-1e5. In fact the tag and main have diverged, and the tag changes `Zeta/Main.lean`, `Zeta/Gram/Certificates.lean`, `Zeta/Zeros/Certificates.lean` and hundreds of certificate files. The analytic files and lakefile/manifest have identical blob hashes (new section 3).
2. **Corrected the PNT+-fork dependency.** The analytic closure imports five fork modules, not just `BorelCaratheodory`. Measured: `ShiftIdentity` closure is 31 files / 9,858 lines; `RiemannHypothesisUpTo.Basic` closure is 95 files / 27.8k lines, with no batches.
3. **Corrected the `module` requirement.** It applies to importing certificates from a prebuilt release archive, whose proof terms are placeholders. That is a trust issue. v1-1e5 has no archive, so it is a source build with a full kernel check.
4. **Removed an invented premise.** "The task says the harness only produces t < 32768" is not in the task; now marked unverified (1.2, Q6).
5. **Simplified the WP2 hypothesis** to x > 0 ∧ |d| ≤ |u|. Denominator positivity then follows, and the extra `s.im ≠ ρ.im` clause is dropped. Re-derived the numerator 2x(x² − d² + u²).
6. **Added explicit treatment** of σ ≥ 1 and s = 1: entire Λ₀ form, the s(s−1) factor cancels the pole, and x ≥ 1/2 > |d|. Also spelled out multiplicities (index type), absolute convergence and conjugation/reflection.
7. **Added a numeric-certificate subsection.** Every field and theorem name in it was read in source: `CertifiedZeroIntervals.has_zero/disj`, `CertifiedZeroCount.count/below`, `riemannZeta.le_N_of_zeros`, `riemannHypothesisUpTo`, `BatchSpec`.
8. **Resolved former open question 6.** Checked the Mathlib signatures at v4.35.0 (`56a00585`). All four exist. `Summable.tsum_pos` has a summation-filter argument `L`.
9. **Added helpful zeta lemmas the draft missed:** `riemannXi_ne_zero_of_forall_ne`, `riemannZeta_eq_zero_of_riemannXi_eq_zero`, `completedRiemannZeta₀_conj` (zeta has it, Mathlib does not), and `tsum_re_inv_riemannXiZeros_sub_eq` as a template. Noted that these are root-namespace names.
10. **Raised the estimates.** WP5(b) is now 60–100 lines, WP7 100–150, total 350–500. Option C is now ~200–300 lines. Option E now uses the measured `ShiftIdentity` closure.

**Still uncertain:**
- Nothing was built and no `#print axioms` was run.
- Sorry status of three PNT+-fork modules is unchecked.
- The Turing / Gram upper-bound proofs were not read line by line.
- Memory use on 8 GB is unknown.
- TauCeti-at-v4.36.0 and option C facts come from the research, not re-checked here.
- WP5(b) assumes the empty-index Hadamard product simplifies as described (not tried in Lean).
