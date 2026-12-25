/-
On a horizontal segment symmetric about Re s = 1/2, a positive real part of
ζ' makes Re ζ strictly increasing. A zero away from the line would give two
zeros on the same segment by reflection. On the line, the same inequality
makes Im ζ strictly increasing in height, giving uniqueness. In each
application, the inequality on the real rectangle remains a hypothesis.
-/
module

public import Mathlib.Analysis.Calculus.Deriv.MeanValue
public import Mathlib.Analysis.Calculus.Deriv.Shift
public import Mathlib.Analysis.Complex.RealDeriv
public import Mathlib.NumberTheory.Harmonic.ZetaAsymp
public import Mathlib.NumberTheory.LSeries.HardyZ

public section

open Complex
open scoped ComplexConjugate

namespace Zeta

private lemma ne_pole {x : ℝ} (t : ℝ) (hx : x < 1) :
    (x : ℂ) + t * I ≠ 1 := by
  intro h
  exact hx.ne (by simpa using congrArg Complex.re h)

/-- In the open critical strip, reflection keeps the height of a zero fixed. -/
theorem zeta_zero_reflection {x t : ℝ} (hx : x ∈ Set.Ioo (0 : ℝ) 1)
    (hz : riemannZeta ((x : ℂ) + t * I) = 0) :
    riemannZeta (((1 - x : ℝ) : ℂ) + t * I) = 0 := by
  have hneg : ∀ n : ℕ, (x : ℂ) + t * I ≠ -n := by
    intro n h
    have hre := congrArg Complex.re h
    simp at hre
    linarith [hx.1, Nat.cast_nonneg (α := ℝ) n]
  have e : ((1 - x : ℝ) : ℂ) + t * I = conj (1 - ((x : ℂ) + t * I)) := by
    apply Complex.ext <;> simp
  rw [e, riemannZeta_conj, riemannZeta_one_sub hneg (ne_pole t hx.2), hz, mul_zero, map_zero]

/-- Re ζ increases strictly on a horizontal segment where Re ζ' is positive. -/
theorem strictMonoOn_re_zeta {a t : ℝ} (ha : 0 < a)
    (hpos : ∀ x ∈ Set.Icc a (1 - a), 0 < (deriv riemannZeta ((x : ℂ) + t * I)).re) :
    StrictMonoOn (fun x : ℝ => (riemannZeta ((x : ℂ) + t * I)).re) (Set.Icc a (1 - a)) := by
  have hd : ∀ x ∈ Set.Icc a (1 - a),
      HasDerivAt (fun y : ℝ => (riemannZeta ((y : ℂ) + t * I)).re)
        (deriv riemannZeta ((x : ℂ) + t * I)).re x := by
    intro x hx
    have h := differentiableAt_riemannZeta (ne_pole (x := x) t (by linarith [hx.2]))
    exact (h.hasDerivAt.comp_add_const (x : ℂ) (t * I)).real_of_complex
  refine strictMonoOn_of_deriv_pos (convex_Icc _ _)
    (fun x hx => (hd x hx).continuousAt.continuousWithinAt) ?_
  intro x hx
  rw [(hd x (interior_subset hx)).deriv]
  exact hpos x (interior_subset hx)

/-- A zero on this segment coincides with its reflection by injectivity of Re ζ. -/
theorem zero_on_line_of_re_deriv_pos {a x t : ℝ} (ha : a ∈ Set.Ioo (0 : ℝ) (1 / 2))
    (hpos : ∀ y ∈ Set.Icc a (1 - a), 0 < (deriv riemannZeta ((y : ℂ) + t * I)).re)
    (hx : x ∈ Set.Icc a (1 - a)) (hz : riemannZeta ((x : ℂ) + t * I) = 0) :
    x = 1 / 2 := by
  have strip : x ∈ Set.Ioo (0 : ℝ) 1 := ⟨ha.1.trans_le hx.1, by linarith [hx.2, ha.1]⟩
  have reflected : 1 - x ∈ Set.Icc a (1 - a) := ⟨by linarith [hx.2], by linarith [hx.1]⟩
  have hz' := zeta_zero_reflection strip hz
  have heq : x = 1 - x :=
    (strictMonoOn_re_zeta ha.1 hpos).injOn hx reflected (by simp only [hz, hz'])
  linarith

/-- In the vertical direction the derivative of Im ζ is also Re ζ'. -/
theorem strictMonoOn_im_zeta {x b c : ℝ} (hx : x < 1)
    (hpos : ∀ t ∈ Set.Icc b c, 0 < (deriv riemannZeta ((x : ℂ) + t * I)).re) :
    StrictMonoOn (fun t : ℝ => (riemannZeta ((x : ℂ) + t * I)).im) (Set.Icc b c) := by
  have hd : ∀ t ∈ Set.Icc b c,
      HasDerivAt (fun u : ℝ => (riemannZeta ((x : ℂ) + u * I)).im)
        (deriv riemannZeta ((x : ℂ) + t * I)).re t := by
    intro t _
    have hline : HasDerivAt (fun z : ℂ => (x : ℂ) + z * I) I (t : ℂ) := by
      simpa using ((hasDerivAt_id' (t : ℂ)).mul_const I).const_add (x : ℂ)
    have h := (differentiableAt_riemannZeta (ne_pole t hx)).hasDerivAt.comp (t : ℂ) hline
    simpa [Function.comp_def, mul_re] using (h.mul_const (-I)).real_of_complex
  refine strictMonoOn_of_deriv_pos (convex_Icc _ _)
    (fun t ht => (hd t ht).continuousAt.continuousWithinAt) ?_
  intro t ht
  rw [(hd t (interior_subset ht)).deriv]
  exact hpos t (interior_subset ht)

/-- The closed rectangle spans eight Q16.16 steps in each direction from
(32768, 926333) / 65536. Positivity is required everywhere, including between
grid points. The conclusion places any zeros in the box on the critical line. -/
theorem first_zero_box
    (hpos : ∀ t ∈ Set.Icc (926325 / 65536 : ℝ) (926341 / 65536),
      ∀ x ∈ Set.Icc (32760 / 65536 : ℝ) (32776 / 65536),
        0 < (deriv riemannZeta ((x : ℂ) + t * I)).re)
    {x t : ℝ} (hx : x ∈ Set.Icc (32760 / 65536 : ℝ) (32776 / 65536))
    (ht : t ∈ Set.Icc (926325 / 65536 : ℝ) (926341 / 65536))
    (hz : riemannZeta ((x : ℂ) + t * I) = 0) :
    x = 1 / 2 := by
  have e : 1 - 32760 / 65536 = (32776 / 65536 : ℝ) := by norm_num
  refine zero_on_line_of_re_deriv_pos (a := 32760 / 65536) (by norm_num [Set.mem_Ioo]) ?_ ?_ hz
  · rw [e]
    exact hpos t ht
  · rw [e]
    exact hx

section Band

-- Each of the 128 hypotheses concerns a closed cell and the full height range.
variable (hpos : ∀ k : ℕ, k < 128 →
    ∀ t ∈ Set.Icc (926325 / 65536 : ℝ) (926341 / 65536),
    ∀ x ∈ Set.Icc ((k : ℝ) / 128) (((k : ℝ) + 1) / 128),
      0 < (deriv riemannZeta ((x : ℂ) + t * I)).re)
include hpos

/-- The cell with index floor(128 x) covers each x in the open critical strip. -/
theorem first_zero_band_positive {t : ℝ}
    (ht : t ∈ Set.Icc (926325 / 65536 : ℝ) (926341 / 65536))
    (x : ℝ) (hx : x ∈ Set.Ioo (0 : ℝ) 1) :
    0 < (deriv riemannZeta ((x : ℂ) + t * I)).re := by
  have h : 0 ≤ 128 * x := by linarith [hx.1]
  refine hpos ⌊128 * x⌋₊ ((Nat.floor_lt h).mpr ?_) t ht x ⟨?_, ?_⟩
  · norm_num
    linarith [hx.2]
  · linarith [Nat.floor_le h]
  · linarith [Nat.lt_floor_add_one (128 * x)]

/-- Every zero in the full width of this band lies on the critical line. -/
theorem first_zero_band {x t : ℝ} (hx : x ∈ Set.Ioo (0 : ℝ) 1)
    (ht : t ∈ Set.Icc (926325 / 65536 : ℝ) (926341 / 65536))
    (hz : riemannZeta ((x : ℂ) + t * I) = 0) :
    x = 1 / 2 := by
  let a := min x (1 - x) / 2
  have ha : 0 < a := half_pos (lt_min hx.1 (sub_pos.mpr hx.2))
  have left : 2 * a ≤ x := by unfold a; linarith [min_le_left x (1 - x)]
  have right : 2 * a ≤ 1 - x := by unfold a; linarith [min_le_right x (1 - x)]
  refine zero_on_line_of_re_deriv_pos (a := a) ⟨ha, by linarith⟩ ?_ ⟨by linarith, by linarith⟩ hz
  intro y hy
  exact first_zero_band_positive hpos ht y ⟨ha.trans_le hy.1, by linarith [hy.2]⟩

/-- There is at most one zero in the band, including its endpoint heights. -/
theorem first_zero_band_unique {x y t u : ℝ}
    (hx : x ∈ Set.Ioo (0 : ℝ) 1) (hy : y ∈ Set.Ioo (0 : ℝ) 1)
    (ht : t ∈ Set.Icc (926325 / 65536 : ℝ) (926341 / 65536))
    (hu : u ∈ Set.Icc (926325 / 65536 : ℝ) (926341 / 65536))
    (hz : riemannZeta ((x : ℂ) + t * I) = 0)
    (hw : riemannZeta ((y : ℂ) + u * I) = 0) :
    x = y ∧ t = u := by
  have ex := first_zero_band hpos hx ht hz
  have ey := first_zero_band hpos hy hu hw
  subst x y
  have hmono := strictMonoOn_im_zeta (x := 1 / 2) (by norm_num)
    (fun v hv => first_zero_band_positive hpos hv _ (by norm_num [Set.mem_Ioo]))
  exact ⟨rfl, hmono.injOn ht hu (by simp only [hz, hw])⟩

/-- The two signs put a zero strictly between the adjacent grid heights.
The cell bounds force this to be the only zero in the entire band. -/
theorem first_zero_band_existsUnique
    (hlo : hardyZ (926333 / 65536) < 0) (hhi : 0 < hardyZ (926334 / 65536)) :
    ∃! t₀ : ℝ, t₀ ∈ Set.Ioo (926333 / 65536 : ℝ) (926334 / 65536) ∧
      ∀ x ∈ Set.Ioo (0 : ℝ) 1, ∀ t ∈ Set.Icc (926325 / 65536 : ℝ) (926341 / 65536),
        riemannZeta ((x : ℂ) + t * I) = 0 ↔ x = 1 / 2 ∧ t = t₀ := by
  have hle : (926333 / 65536 : ℝ) ≤ 926334 / 65536 := by norm_num
  obtain ⟨t₀, hmid, hzero⟩ :=
    intermediate_value_Ioo hle continuous_hardyZ.continuousOn ⟨hlo, hhi⟩
  have hz := (hardyZ_eq_zero_iff t₀).mp hzero
  have ht₀ : t₀ ∈ Set.Icc (926325 / 65536 : ℝ) (926341 / 65536) :=
    ⟨by linarith [hmid.1], by linarith [hmid.2]⟩
  have hx₀ : (1 / 2 : ℝ) ∈ Set.Ioo (0 : ℝ) 1 := by norm_num [Set.mem_Ioo]
  have hz₀ : riemannZeta (((1 / 2 : ℝ) : ℂ) + t₀ * I) = 0 := by simpa using hz
  refine ⟨t₀, ⟨hmid, ?_⟩, ?_⟩
  · intro x hx t ht
    constructor
    · exact fun hw => first_zero_band_unique hpos hx hx₀ ht ht₀ hw hz₀
    · rintro ⟨rfl, rfl⟩
      exact hz₀
  · intro u hu
    exact ((hu.2 _ hx₀ t₀ ht₀).mp hz₀).2.symm

end Band

/-- A bisection certifies a closed rectangle only when both children are covered.
Each leaf requires a derivative bound on its entire rectangle. -/
inductive PositiveCover : ℝ → ℝ → ℝ → ℝ → Prop where
  | leaf {a b c d : ℝ} (h : ∀ t ∈ Set.Icc c d, ∀ x ∈ Set.Icc a b,
      0 < (deriv riemannZeta ((x : ℂ) + t * I)).re) : PositiveCover a b c d
  | splitSigma {a b c d : ℝ} :
      PositiveCover a ((a + b) / 2) c d → PositiveCover ((a + b) / 2) b c d →
      PositiveCover a b c d
  | splitT {a b c d : ℝ} :
      PositiveCover a b c ((c + d) / 2) → PositiveCover a b ((c + d) / 2) d →
      PositiveCover a b c d

/-- Every point, including a point on a split, inherits a leaf bound. -/
theorem PositiveCover.positive {a b c d : ℝ} (cover : PositiveCover a b c d) :
    ∀ t ∈ Set.Icc c d, ∀ x ∈ Set.Icc a b, 0 < (deriv riemannZeta ((x : ℂ) + t * I)).re := by
  induction cover with
  | leaf h => exact h
  | @splitSigma a b c d _ _ left right =>
    intro t ht x hx
    rcases le_total x ((a + b) / 2) with h | h
    · exact left t ht x ⟨hx.1, h⟩
    · exact right t ht x ⟨h, hx.2⟩
  | @splitT a b c d _ _ lower upper =>
    intro t ht x hx
    rcases le_total t ((c + d) / 2) with h | h
    · exact lower t ⟨ht.1, h⟩ x hx
    · exact upper t ⟨h, ht.2⟩ x hx

/-- A positive cover rules out off-line zeros at every real height in [14, 15]. -/
theorem zero_on_line_of_positive_cover (cover : PositiveCover 0 1 14 15) {x t : ℝ}
    (hx : x ∈ Set.Ioo (0 : ℝ) 1) (ht : t ∈ Set.Icc (14 : ℝ) 15)
    (hz : riemannZeta ((x : ℂ) + t * I) = 0) : x = 1 / 2 := by
  -- The symmetric segment with left endpoint x(1-x) contains x.
  have ha := mul_pos hx.1 (sub_pos.mpr hx.2)
  refine zero_on_line_of_re_deriv_pos (a := x * (1 - x))
    ⟨ha, by nlinarith [sq_nonneg (2 * x - 1)]⟩ ?_
    ⟨by nlinarith [sq_nonneg x], by nlinarith [sq_nonneg (1 - x)]⟩ hz
  intro y hy
  exact cover.positive t ht y ⟨ha.le.trans hy.1, by linarith [hy.2]⟩

end Zeta

/-- info: 'Zeta.first_zero_box' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms Zeta.first_zero_box

/-- info: 'Zeta.first_zero_band' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms Zeta.first_zero_band

/-- info: 'Zeta.first_zero_band_unique' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms Zeta.first_zero_band_unique

/-- info: 'Zeta.first_zero_band_existsUnique' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms Zeta.first_zero_band_existsUnique

/-- info: 'Zeta.PositiveCover.positive' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms Zeta.PositiveCover.positive

/-- info: 'Zeta.zero_on_line_of_positive_cover' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in
#print axioms Zeta.zero_on_line_of_positive_cover
