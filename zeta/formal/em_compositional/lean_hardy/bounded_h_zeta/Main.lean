module

public import BoundedH.Basic
public import Zeta.ArgZeta.ShiftIdentity
public import Zeta.Main
public import Mathlib.NumberTheory.LSeries.HurwitzZetaValues

/-!
# Bounded H: `|ξ(σ + t i)|` is strictly increasing in `σ > 1/2` for `|t| ≤ 32768`

Work packages WP1, WP3-WP6 and WP8 of `BOUNDED_H_SCOPE.md` (zeta-formal,
`formal/em_compositional/lean_hardy/`). The proof does not assume the Riemann
hypothesis. It uses

* the Hadamard product of `ξ`, through its partial fractions
  (`logDeriv_riemannXi_eq`) and the cancellation of the Hadamard constant
  (`hadamardConst_add_tsum_re_inv_riemannXiZeros_eq_zero`), from smmercuri/zeta;
* the reflection `ρ ↦ 1 - conj ρ` of the zeros with multiplicity
  (`tsum_riemannXiZeros_one_sub_conj`), from smmercuri/zeta;
* the kernel-checked zero verification `Zeta.riemannHypothesisUpTo_100013`;
* the pair inequality and the monotonicity lemma of `BoundedH.Basic`.

`riemannXi` is smmercuri/zeta's entire `ξ(s) = ½ s (s-1) Λ₀(s) + ½`, which equals
`½ s (s-1) Λ(s)` away from `s = 0, 1`.

## Main results

* `BoundedH.re_logDeriv_riemannXi_pos`: under `RiemannHypothesisUpTo T` with
  `|t| + 1/2 ≤ T`, `Re ξ'/ξ (σ + t i) > 0` for every `σ > 1/2`.
* `BoundedH.strictMonoOn_norm_riemannXi_of_upTo`: the same hypotheses give strict
  increase of `σ ↦ ‖ξ(σ + t i)‖` on `σ > 1/2`.
* `BoundedH.boundedH`: for `|t| ≤ 32768`, unconditionally.
-/

@[expose] public section

open Complex
open scoped Real

namespace BoundedH

/-! ### WP1: the real part of `ξ'/ξ` is the sum over the zeros -/

/-- WP1. Off the zeros, `Re ξ'/ξ(s) = ∑ᵢ Re 1/(s - ρᵢ)`: the Hadamard constant and
`∑ᵢ Re 1/ρᵢ` cancel. -/
theorem re_logDeriv_riemannXi_eq_tsum {s : ℂ} (hs : ∀ i, s ≠ riemannXiZeros i) :
    (logDeriv riemannXi s).re = ∑' i, ((s - riemannXiZeros i)⁻¹).re := by
  have hPair := summable_re_inv_riemannXiZeros_sub hs
  have hkey := congrArg Complex.re (logDeriv_riemannXi_eq hs)
  rw [Complex.add_re, Complex.re_tsum (summable_partial_fraction hs),
    tsum_congr (fun i ↦ by rw [Complex.add_re, one_div, one_div]),
    hPair.tsum_add summable_re_inv_riemannXiZeros] at hkey
  linarith [hadamardConst_add_tsum_re_inv_riemannXiZeros_eq_zero]

/-! ### WP4: the zero verification, zero by zero -/

/-- WP4. If RH holds below height `T` and `|t| + 1/2 ≤ T`, every zero `ρ` of `ξ`
satisfies `|Re ρ - 1/2| ≤ |t - Im ρ|`: either it is on the line, or it is at least
`1/2` away from height `t` while `|Re ρ - 1/2| < 1/2`. -/
theorem abs_re_sub_half_le {T t : ℝ} (hRH : RiemannHypothesisUpTo T) (ht : |t| + 1 / 2 ≤ T)
    (i : RiemannXiZerosIndex) :
    |(riemannXiZeros i).re - 1 / 2| ≤ |t - (riemannXiZeros i).im| := by
  set ρ := riemannXiZeros i
  have h0 : 0 < ρ.re := riemannXiZeros_re_pos i
  have h1 : ρ.re < 1 := riemannXiZeros_re_lt_one i
  by_cases him : |ρ.im| < T
  · have hζ : riemannZeta ρ = 0 :=
      riemannZeta_eq_zero_of_riemannXi_eq_zero (riemannXi_riemannXiZeros_eq_zero i)
    have hnt : ¬∃ n : ℕ, ρ = -2 * (n + 1) := by
      rintro ⟨n, hn⟩
      have : ρ.re = -2 * ((n : ℝ) + 1) := by rw [hn]; simp
      have hn0 : (0 : ℝ) ≤ n := Nat.cast_nonneg n
      linarith
    have hne1 : ρ ≠ 1 := by
      intro h; rw [h, Complex.one_re] at h1; exact lt_irrefl _ h1
    rw [hRH ρ hζ hnt hne1 him, sub_self, abs_zero]
    exact abs_nonneg _
  · replace him : T ≤ |ρ.im| := not_lt.mp him
    have hfar : 1 / 2 ≤ |t - ρ.im| := by
      have := abs_sub_abs_le_abs_sub ρ.im t
      rw [abs_sub_comm] at this
      linarith
    have hnear : |ρ.re - 1 / 2| < 1 / 2 := by
      rw [abs_lt]; constructor <;> linarith
    linarith

/-! ### WP6: positivity on the half-line -/

/-- A point `σ + t i` with `σ > 1/2` is not a zero of `ξ`, under the hypotheses of WP4. -/
theorem ne_riemannXiZeros {T t σ : ℝ} (hRH : RiemannHypothesisUpTo T) (ht : |t| + 1 / 2 ≤ T)
    (hσ : 1 / 2 < σ) (i : RiemannXiZerosIndex) :
    (σ : ℂ) + t * I ≠ riemannXiZeros i := by
  intro h
  have hb := abs_re_sub_half_le hRH ht i
  have hre : ((σ : ℂ) + t * I).re = σ := by simp
  have him : ((σ : ℂ) + t * I).im = t := by simp
  rw [← h, hre, him, sub_self, abs_zero] at hb
  have : 0 < σ - 1 / 2 := by linarith
  rw [abs_of_pos this] at hb
  linarith

/-- WP3 and WP6. Under `RiemannHypothesisUpTo T` with `|t| + 1/2 ≤ T`, and given one zero
of `ξ` (WP5), `Re ξ'/ξ(σ + t i) > 0` for `σ > 1/2`. Each zero is averaged with its
reflection `1 - conj ρ`; every pair contributes a positive amount. -/
theorem re_logDeriv_riemannXi_pos_of_nonempty [Nonempty RiemannXiZerosIndex]
    {T t σ : ℝ} (hRH : RiemannHypothesisUpTo T) (ht : |t| + 1 / 2 ≤ T) (hσ : 1 / 2 < σ) :
    0 < (logDeriv riemannXi ((σ : ℂ) + t * I)).re := by
  set s : ℂ := (σ : ℂ) + t * I with hs_def
  have hs : ∀ i, s ≠ riemannXiZeros i := ne_riemannXiZeros hRH ht hσ
  have hsre : s.re = σ := by simp [hs_def]
  have hsim : s.im = t := by simp [hs_def]
  set f : ℂ → ℝ := fun z ↦ ((s - z)⁻¹).re with hf
  have hsum : Summable (fun i ↦ f (riemannXiZeros i)) := summable_re_inv_riemannXiZeros_sub hs
  have hsum' : Summable (fun i ↦ f (1 - starRingEnd ℂ (riemannXiZeros i))) :=
    (summable_riemannXiZeros_one_sub_conj_iff f).mpr hsum
  have hrefl : ∑' i, f (riemannXiZeros i) = ∑' i, f (1 - starRingEnd ℂ (riemannXiZeros i)) :=
    tsum_riemannXiZeros_one_sub_conj f
  have hpair : ∀ i, 0 < f (riemannXiZeros i) + f (1 - starRingEnd ℂ (riemannXiZeros i)) := by
    intro i
    have hb := abs_re_sub_half_le hRH ht i
    rw [← hsim] at hb
    exact pair_re_pos (by rw [hsre]; exact hσ) hb
  have hpos : 0 < ∑' i, (f (riemannXiZeros i) + f (1 - starRingEnd ℂ (riemannXiZeros i))) :=
    (hsum.add hsum').tsum_pos (fun i ↦ (hpair i).le) (Classical.arbitrary _)
      (hpair (Classical.arbitrary _))
  rw [(hsum.tsum_add hsum'), ← hrefl] at hpos
  rw [re_logDeriv_riemannXi_eq_tsum hs]
  change 0 < ∑' i, f (riemannXiZeros i)
  linarith

/-! ### WP5: `ξ` has a zero -/

/-- `ξ(2) = π/6`. -/
theorem riemannXi_two : riemannXi 2 = (π : ℂ) / 6 := by
  have hΓ : Gammaℝ 2 = (π : ℂ)⁻¹ := by
    rw [Gammaℝ_def]
    norm_num [Complex.Gamma_one, Complex.cpow_neg_one]
  have hΓne : Gammaℝ 2 ≠ 0 := by
    rw [hΓ]; exact inv_ne_zero (ofReal_ne_zero.mpr Real.pi_ne_zero)
  have hζ := riemannZeta_def_of_ne_zero (s := 2) two_ne_zero
  rw [riemannZeta_two, hΓ] at hζ
  have hΛ : completedRiemannZeta 2 = (π : ℂ) / 6 := by
    have hpi : (π : ℂ) ≠ 0 := ofReal_ne_zero.mpr Real.pi_ne_zero
    field_simp at hζ
    linear_combination (-1 / 6 : ℂ) * hζ
  rw [riemannXi_eq_mul_completedRiemannZeta two_ne_zero (by norm_num), hΛ]
  ring

/-- WP5. `ξ` has at least one zero. If it had none, the Hadamard product would make it
`½ e^{Bs}` with `B` real; `ξ(1) = ½` forces `B = 0`, contradicting `ξ(2) = π/6`. -/
theorem nonempty_riemannXiZerosIndex : Nonempty RiemannXiZerosIndex := by
  by_contra hne
  rw [not_nonempty_iff] at hne
  obtain ⟨B, hB⟩ := riemannXi_eq_hadamard_product
  have hP : ∀ s, riemannXiCanonicalProduct riemannXiZeros s = 1 := fun s ↦ tprod_empty
  have h1 := hB 1
  rw [riemannXi_one, hP, mul_one, mul_one] at h1
  have hexp : Complex.exp (B : ℂ) = 1 := by linear_combination -2 * h1
  have hB0 : B = 0 := by
    have : Real.exp B = 1 := by exact_mod_cast hexp
    simpa using this
  have h2 := hB 2
  rw [riemannXi_two, hP, hB0] at h2
  simp only [ofReal_zero, zero_mul, Complex.exp_zero, mul_one] at h2
  have hpi : (π : ℂ) = 3 := by linear_combination 6 * h2
  have : π = 3 := by exact_mod_cast hpi
  linarith [Real.pi_gt_three]

/-! ### WP8: the statements -/

/-- Under `RiemannHypothesisUpTo T` with `|t| + 1/2 ≤ T`: `Re ξ'/ξ(σ + t i) > 0` for
`σ > 1/2`. -/
theorem re_logDeriv_riemannXi_pos {T t σ : ℝ} (hRH : RiemannHypothesisUpTo T)
    (ht : |t| + 1 / 2 ≤ T) (hσ : 1 / 2 < σ) :
    0 < (logDeriv riemannXi ((σ : ℂ) + t * I)).re :=
  haveI := nonempty_riemannXiZerosIndex
  re_logDeriv_riemannXi_pos_of_nonempty hRH ht hσ

/-- Conditional bounded H: under `RiemannHypothesisUpTo T` with `|t| + 1/2 ≤ T`,
`σ ↦ ‖ξ(σ + t i)‖` is strictly increasing on `σ > 1/2`. -/
theorem strictMonoOn_norm_riemannXi_of_upTo {T t : ℝ} (hRH : RiemannHypothesisUpTo T)
    (ht : |t| + 1 / 2 ≤ T) :
    StrictMonoOn (fun σ : ℝ ↦ ‖riemannXi ((σ : ℂ) + t * I)‖) (Set.Ioi (1 / 2)) :=
  strictMonoOn_norm_of_re_logDeriv_pos differentiable_riemannXi t (1 / 2)
    (fun _ hσ ↦ riemannXi_ne_zero_of_forall_ne (ne_riemannXiZeros hRH ht hσ))
    (fun _ hσ ↦ re_logDeriv_riemannXi_pos hRH ht hσ)

/-- Bounded H up to the verified height: for `|t| ≤ 100012.5`. -/
theorem strictMonoOn_norm_riemannXi {t : ℝ} (ht : |t| + 1 / 2 ≤ 100013) :
    StrictMonoOn (fun σ : ℝ ↦ ‖riemannXi ((σ : ℂ) + t * I)‖) (Set.Ioi (1 / 2)) :=
  strictMonoOn_norm_riemannXi_of_upTo Zeta.riemannHypothesisUpTo_100013 ht

/-- **Bounded H**, the hypothesis behind Assume 2 of the RH harness: for `|t| ≤ 32768`
and `1/2 < σ₁ < σ₂`, `‖ξ(σ₁ + t i)‖ < ‖ξ(σ₂ + t i)‖`. -/
theorem boundedH {t σ₁ σ₂ : ℝ} (ht : |t| ≤ 32768) (h₁ : 1 / 2 < σ₁) (h₁₂ : σ₁ < σ₂) :
    ‖riemannXi ((σ₁ : ℂ) + t * I)‖ < ‖riemannXi ((σ₂ : ℂ) + t * I)‖ :=
  strictMonoOn_norm_riemannXi (by linarith) h₁ (show (1 : ℝ) / 2 < σ₂ by linarith) h₁₂

end BoundedH

/-! The build fails if any of these picks up an axiom other than the standard three. -/

/-- info: 'BoundedH.boundedH' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms BoundedH.boundedH

/-- info: 'BoundedH.strictMonoOn_norm_riemannXi_of_upTo' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms BoundedH.strictMonoOn_norm_riemannXi_of_upTo
