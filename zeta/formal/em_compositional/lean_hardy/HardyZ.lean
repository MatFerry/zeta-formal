/-
Sign changes of Hardy's Z function locate zeros of zeta on the critical line.

Mathlib (`Mathlib.NumberTheory.LSeries.HardyZ`) defines

    Z(t) = Λ(1/2 + it) / |Γℝ(1/2 + it)|

and proves that Z is real-valued and continuous, that |Z(t)| = |ζ(1/2 + it)|,
and that Z(t) = 0 exactly when ζ(1/2 + it) = 0. This file adds:

* `Zeta.exists_zeta_zero_of_hardyZ_sign_change`: if Z(t₁) and Z(t₂) have
  opposite signs, ζ(1/2 + it) = 0 for some t strictly between them.
* `Zeta.exists_zeta_zero_of_gram_signs`: the same in Gram's-law form, signs
  (-1)^n at t₁ and (-1)^(n+1) at t₂, which is what the Gram-point harness
  (formal/em_compositional/gram) checks on the RTL value of Z.
* `Zeta.exists_zeta_zero_of_points_opposite`: the same conclusion from the
  test the end-to-end harness asserts (`ap_opposite_across_t`), namely
  Re(ζ(s₁) · conj ζ(s₂)) < 0 on the critical line, under one hypothesis on
  the archimedean factor: Re(Γℝ(s₁) · conj Γℝ(s₂)) > 0, i.e. its phase turns
  by less than a quarter turn between the two points.

What this does not cover: that the hypothesis on Γℝ holds for a given pair of
grid points (it is a statement about the phase of Γ, true for points 2⁻¹⁶
apart but not proved here), and that the evaluator's output has the same
direction as the true ζ (that needs an error bound for the Euler–Maclaurin
evaluation).

    cd formal/em_compositional/lean_hardy && lake build
-/
import Mathlib.NumberTheory.LSeries.HardyZ

open Complex
open scoped ComplexConjugate

namespace Zeta

/-- A sign change of Hardy's Z function gives a zero of ζ on the critical line,
strictly between the two heights. -/
theorem exists_zeta_zero_of_hardyZ_sign_change {t₁ t₂ : ℝ} (h : t₁ ≤ t₂)
    (hsign : hardyZ t₁ * hardyZ t₂ < 0) :
    ∃ t ∈ Set.Ioo t₁ t₂, riemannZeta (1 / 2 + t * I) = 0 := by
  have hcont : ContinuousOn hardyZ (Set.Icc t₁ t₂) := continuous_hardyZ.continuousOn
  rcases mul_neg_iff.mp hsign with ⟨hpos, hneg⟩ | ⟨hneg, hpos⟩
  · obtain ⟨t, ht, hz⟩ := intermediate_value_Ioo' h hcont ⟨hneg, hpos⟩
    exact ⟨t, ht, (hardyZ_eq_zero_iff t).mp hz⟩
  · obtain ⟨t, ht, hz⟩ := intermediate_value_Ioo h hcont ⟨hneg, hpos⟩
    exact ⟨t, ht, (hardyZ_eq_zero_iff t).mp hz⟩

/-- Gram's-law form, as the Gram-point harness checks it: if Z has sign
(-1)^n at t₁ and (-1)^(n+1) at t₂, ζ vanishes on the critical line strictly
between. The heights need not be exact Gram points. -/
theorem exists_zeta_zero_of_gram_signs {t₁ t₂ : ℝ} (n : ℕ) (h : t₁ ≤ t₂)
    (h₁ : 0 < (-1) ^ n * hardyZ t₁) (h₂ : 0 < (-1) ^ (n + 1) * hardyZ t₂) :
    ∃ t ∈ Set.Ioo t₁ t₂, riemannZeta (1 / 2 + t * I) = 0 := by
  refine exists_zeta_zero_of_hardyZ_sign_change h ?_
  have hprod : 0 < ((-1) ^ n * hardyZ t₁) * ((-1) ^ (n + 1) * hardyZ t₂) := mul_pos h₁ h₂
  have hsq : ((-1 : ℝ) ^ n) * (-1) ^ (n + 1) = -1 := by
    rw [pow_succ, ← mul_assoc, ← pow_two, ← pow_mul, mul_comm n 2, pow_mul]; norm_num
  nlinarith [hprod, hsq]

private lemma half_add_mul_I_ne_zero (t : ℝ) : (1 : ℂ) / 2 + t * I ≠ 0 := by
  intro h
  have hre : ((1 : ℂ) / 2 + t * I).re = 0 := by rw [h]; simp
  norm_num at hre

private lemma Gammaℝ_half_ne_zero (t : ℝ) : Gammaℝ (1 / 2 + t * I) ≠ 0 :=
  Gammaℝ_ne_zero_of_re_pos (by simp)

/-- On the critical line ζ = Z · |Γℝ| / Γℝ. -/
private lemma zeta_eq_hardyZ (t : ℝ) :
    riemannZeta (1 / 2 + t * I) =
      (hardyZ t : ℂ) * (‖Gammaℝ (1 / 2 + t * I)‖ : ℂ) / Gammaℝ (1 / 2 + t * I) := by
  have hn : (‖Gammaℝ (1 / 2 + t * I)‖ : ℂ) ≠ 0 := by
    exact_mod_cast norm_ne_zero_iff.mpr (Gammaℝ_half_ne_zero t)
  rw [riemannZeta_def_of_ne_zero (half_add_mul_I_ne_zero t), ofReal_hardyZ,
    div_mul_cancel₀ _ hn]

/-- Pure algebra: (z₁ |g₁| / g₁) · conj (z₂ |g₂| / g₂) is a real multiple of
conj g₁ · g₂. -/
private lemma scaled_mul_conj (z₁ z₂ : ℝ) {g₁ g₂ : ℂ} (h₁ : g₁ ≠ 0) (h₂ : g₂ ≠ 0) :
    (z₁ : ℂ) * (‖g₁‖ : ℂ) / g₁ * conj ((z₂ : ℂ) * (‖g₂‖ : ℂ) / g₂) =
      ((z₁ * z₂ / (‖g₁‖ * ‖g₂‖) : ℝ) : ℂ) * (conj g₁ * g₂) := by
  have n₁ : (‖g₁‖ : ℂ) ≠ 0 := by exact_mod_cast norm_ne_zero_iff.mpr h₁
  have n₂ : (‖g₂‖ : ℂ) ≠ 0 := by exact_mod_cast norm_ne_zero_iff.mpr h₂
  have c₂ : conj g₂ ≠ 0 := (map_ne_zero _).mpr h₂
  have e₁ : g₁ * conj g₁ = (‖g₁‖ : ℂ) ^ 2 := by
    rw [mul_conj, normSq_eq_norm_sq]; push_cast; ring
  have e₂ : g₂ * conj g₂ = (‖g₂‖ : ℂ) ^ 2 := by
    rw [mul_conj, normSq_eq_norm_sq]; push_cast; ring
  rw [map_div₀, map_mul, conj_ofReal, conj_ofReal]
  push_cast
  field_simp
  linear_combination (-(↑z₁ * ↑z₂) * (g₂ * conj g₂)) * e₁ + (-(↑z₁ * ↑z₂) * (‖g₁‖ : ℂ) ^ 2) * e₂

/-- The real part of ζ(s₁) · conj ζ(s₂) on the critical line has the sign of
Z(t₁) · Z(t₂) times Re(Γℝ(s₁) · conj Γℝ(s₂)). -/
private lemma re_zeta_mul_conj (t₁ t₂ : ℝ) :
    (riemannZeta (1 / 2 + t₁ * I) * conj (riemannZeta (1 / 2 + t₂ * I))).re =
      hardyZ t₁ * hardyZ t₂ *
        ((Gammaℝ (1 / 2 + t₁ * I) * conj (Gammaℝ (1 / 2 + t₂ * I))).re /
          (‖Gammaℝ (1 / 2 + t₁ * I)‖ * ‖Gammaℝ (1 / 2 + t₂ * I)‖)) := by
  rw [zeta_eq_hardyZ, zeta_eq_hardyZ,
    scaled_mul_conj _ _ (Gammaℝ_half_ne_zero t₁) (Gammaℝ_half_ne_zero t₂), re_ofReal_mul]
  have hre : ∀ a b : ℂ, (conj a * b).re = (a * conj b).re := by
    intro a b; simp only [mul_re, conj_re, conj_im]; ring
  rw [hre]
  ring

/-- The harness test `ap_opposite_across_t`, read on the true ζ: if ζ at two
heights on the critical line points opposite ways, and the archimedean factor
turns by less than a quarter turn between them, ζ vanishes in between. -/
theorem exists_zeta_zero_of_points_opposite {t₁ t₂ : ℝ} (h : t₁ ≤ t₂)
    (hgamma : 0 < (Gammaℝ (1 / 2 + t₁ * I) * conj (Gammaℝ (1 / 2 + t₂ * I))).re)
    (hopp : (riemannZeta (1 / 2 + t₁ * I) * conj (riemannZeta (1 / 2 + t₂ * I))).re < 0) :
    ∃ t ∈ Set.Ioo t₁ t₂, riemannZeta (1 / 2 + t * I) = 0 := by
  refine exists_zeta_zero_of_hardyZ_sign_change h ?_
  rw [re_zeta_mul_conj] at hopp
  have hpos : 0 < (Gammaℝ (1 / 2 + t₁ * I) * conj (Gammaℝ (1 / 2 + t₂ * I))).re /
      (‖Gammaℝ (1 / 2 + t₁ * I)‖ * ‖Gammaℝ (1 / 2 + t₂ * I)‖) := by
    apply div_pos hgamma
    exact mul_pos (norm_pos_iff.mpr (Gammaℝ_half_ne_zero t₁))
      (norm_pos_iff.mpr (Gammaℝ_half_ne_zero t₂))
  exact neg_of_mul_neg_left hopp hpos.le

end Zeta
