/-
Bounded H, the Mathlib-only parts (work packages WP2 and WP7 of
`BOUNDED_H_SCOPE.md`).

Bounded H is the statement behind Assume 2 of the RH harness
(`a_xi_monotone_column` in `../e2e/zeta_em_e2e.sv`): for |t| up to 32768,
`|xi(σ + t i)|` is strictly increasing in σ on σ > 1/2. The scope proves it
from the Hadamard product of xi, which gives
  Re xi'/xi (s) = ∑ over the zeros ρ of Re 1/(s - ρ),
plus the zeros below height 100013 (smmercuri/zeta, Lean v4.35.0). Those
parts are not here. This file holds the two steps that need only Mathlib:

* WP2, `BoundedH.pair_pos` and `BoundedH.pair_re_pos`: a zero ρ and its
  reflection 1 - conj ρ contribute a positive amount to Re 1/(s - ρ) when
  Re s > 1/2 and |Re ρ - 1/2| ≤ |Im s - Im ρ|.
* WP7, `BoundedH.strictMonoOn_norm_of_re_logDeriv_pos`: if f is
  differentiable, has no zero on the half-line σ > a at height t, and
  Re f'/f > 0 there, then σ ↦ ‖f (σ + t i)‖ is strictly increasing there.
-/
import Mathlib.Analysis.Calculus.Deriv.MeanValue
import Mathlib.Analysis.Calculus.Deriv.Shift
import Mathlib.Analysis.Calculus.LogDeriv
import Mathlib.Analysis.Complex.RealDeriv
import Mathlib.Analysis.InnerProductSpace.Calculus

open Complex

namespace BoundedH

/-! ### WP2: the pair inequality -/

/-- With x = σ - 1/2, d = β - 1/2, u = t - γ: the contributions of the zero
β + iγ and of its reflection (1 - β) + iγ add up to a positive number when
x > 0 and |d| ≤ |u|. The sum is 2x(x² - d² + u²) / (denominators). -/
theorem pair_pos {x d u : ℝ} (hx : 0 < x) (hdu : |d| ≤ |u|) :
    0 < (x - d) / ((x - d) ^ 2 + u ^ 2) + (x + d) / ((x + d) ^ 2 + u ^ 2) := by
  have hdu2 : d ^ 2 ≤ u ^ 2 := sq_le_sq.mpr hdu
  have h1 : 0 < (x - d) ^ 2 + u ^ 2 := by nlinarith [sq_nonneg (x - d - d), sq_nonneg d]
  have h2 : 0 < (x + d) ^ 2 + u ^ 2 := by nlinarith [sq_nonneg (x + d + d), sq_nonneg d]
  rw [div_add_div _ _ h1.ne' h2.ne']
  apply div_pos _ (mul_pos h1 h2)
  have key : (x - d) * ((x + d) ^ 2 + u ^ 2) + ((x - d) ^ 2 + u ^ 2) * (x + d)
      = 2 * x * (x ^ 2 + (u ^ 2 - d ^ 2)) := by ring
  rw [key]
  have : 0 < x ^ 2 + (u ^ 2 - d ^ 2) := by nlinarith
  positivity

/-- WP2 in complex form: for Re s > 1/2 and |Re ρ - 1/2| ≤ |Im s - Im ρ|,
Re 1/(s - ρ) + Re 1/(s - (1 - conj ρ)) > 0. -/
theorem pair_re_pos {s ρ : ℂ} (hs : 1 / 2 < s.re)
    (h : |ρ.re - 1 / 2| ≤ |s.im - ρ.im|) :
    0 < ((s - ρ)⁻¹).re + ((s - (1 - (starRingEnd ℂ) ρ))⁻¹).re := by
  have hx : 0 < s.re - 1 / 2 := by linarith
  have hp := pair_pos (x := s.re - 1 / 2) (d := ρ.re - 1 / 2) (u := s.im - ρ.im) hx h
  have e1 : ((s - ρ)⁻¹).re
      = (s.re - 1 / 2 - (ρ.re - 1 / 2)) /
          ((s.re - 1 / 2 - (ρ.re - 1 / 2)) ^ 2 + (s.im - ρ.im) ^ 2) := by
    rw [inv_re, normSq_apply]
    simp only [sub_re, sub_im]
    ring_nf
  have e2 : ((s - (1 - (starRingEnd ℂ) ρ))⁻¹).re
      = (s.re - 1 / 2 + (ρ.re - 1 / 2)) /
          ((s.re - 1 / 2 + (ρ.re - 1 / 2)) ^ 2 + (s.im - ρ.im) ^ 2) := by
    rw [inv_re, normSq_apply]
    simp only [sub_re, sub_im, one_re, one_im, conj_re, conj_im]
    ring_nf
  rw [e1, e2]
  exact hp

/-! ### WP7: a positive real part of the log-derivative gives strict increase -/

/-- The derivative of σ ↦ f (σ + t i) along the real line. -/
theorem hasDerivAt_vertical {f : ℂ → ℂ} (hf : Differentiable ℂ f) (t σ : ℝ) :
    HasDerivAt (fun y : ℝ => f (y + t * I)) (deriv f (σ + t * I)) σ := by
  have h : HasDerivAt (fun w : ℂ => f (w + t * I)) (deriv f (σ + t * I)) (σ : ℂ) :=
    (hf (σ + t * I)).hasDerivAt.comp_add_const (σ : ℂ) (t * I)
  exact h.comp_ofReal

/-- Re (f' · conj f) = ‖f‖² · Re (f'/f), for f ≠ 0. -/
theorem re_mul_conj_eq {w z : ℂ} (hz : z ≠ 0) :
    (w * (starRingEnd ℂ) z).re = ‖z‖ ^ 2 * (w / z).re := by
  have : w * (starRingEnd ℂ) z = (normSq z : ℂ) * (w / z) := by
    rw [← mul_conj z]
    field_simp
  rw [this, re_ofReal_mul, normSq_eq_norm_sq]

/-- WP7: if f is differentiable, nonzero on σ > a at height t, and
Re f'/f > 0 there, then σ ↦ ‖f (σ + t i)‖ is strictly increasing on σ > a. -/
theorem strictMonoOn_norm_of_re_logDeriv_pos {f : ℂ → ℂ} (hf : Differentiable ℂ f)
    (t a : ℝ) (hne : ∀ σ ∈ Set.Ioi a, f (σ + t * I) ≠ 0)
    (hpos : ∀ σ ∈ Set.Ioi a, 0 < (logDeriv f (σ + t * I)).re) :
    StrictMonoOn (fun σ : ℝ => ‖f (σ + t * I)‖) (Set.Ioi a) := by
  set g : ℝ → ℂ := fun y => f (y + t * I) with hg
  -- φ = ‖g‖² has derivative 2 Re (g' · conj g) = 2 ‖g‖² Re (g'/g).
  have hφ : ∀ σ : ℝ, HasDerivAt (fun y => ‖g y‖ ^ 2)
      (2 * (deriv f (σ + t * I) * (starRingEnd ℂ) (g σ)).re) σ := by
    intro σ
    have := (hasDerivAt_vertical hf t σ).norm_sq
    simpa [Complex.inner, hg] using this
  have hcont : ContinuousOn (fun y => ‖g y‖ ^ 2) (Set.Ioi a) :=
    fun σ _ => (hφ σ).continuousAt.continuousWithinAt
  have hsq : StrictMonoOn (fun y => ‖g y‖ ^ 2) (Set.Ioi a) := by
    apply strictMonoOn_of_deriv_pos (convex_Ioi a) hcont
    intro σ hσ
    rw [interior_Ioi] at hσ
    rw [(hφ σ).deriv, re_mul_conj_eq (hne σ hσ)]
    have hn : 0 < ‖g σ‖ := norm_pos_iff.mpr (hne σ hσ)
    have hl := hpos σ hσ
    rw [logDeriv_apply] at hl
    positivity
  intro σ₁ h₁ σ₂ h₂ h12
  have := hsq h₁ h₂ h12
  exact lt_of_pow_lt_pow_left₀ 2 (norm_nonneg _) this

end BoundedH


/-! The build fails if any of the three theorems picks up another axiom. -/

/-- info: 'BoundedH.pair_pos' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms BoundedH.pair_pos

/-- info: 'BoundedH.pair_re_pos' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms BoundedH.pair_re_pos

/-- info: 'BoundedH.strictMonoOn_norm_of_re_logDeriv_pos' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms BoundedH.strictMonoOn_norm_of_re_logDeriv_pos
