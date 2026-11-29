/-
The arithmetic behind limb_mul: schoolbook multiplication over limbs.

limb_mul splits each WIDTH-bit operand into NT limbs of TW bits, multiplies
every pair of limbs in a mul_tile, shifts the partial product a_i * b_j left
by TW * (i + j) and adds everything in a 2 * WIDTH-bit tree. The JasperGold
job (formal/em_compositional/arith/limb_mul_check.sv) proves, with the tiles
as black boxes, that the hardware returns that shifted sum modulo
2^(2 * WIDTH) with the right limbs going into each tile. This file proves the
remaining arithmetic, for every limb width and limb count:

* `Zeta.sum_limbs`: a number below B^n is the sum of its base-B limbs.
* `Zeta.schoolbook`: a * b is the sum over i, j of a_i * b_j * B^(i + j).
* `Zeta.schoolbook_mod`: and reducing that sum modulo B^(2n) changes
  nothing, so the truncating adder tree loses no bits.

With B = 2^TW and n = NT these are the facts limb_mul relies on.
-/
import Mathlib.Algebra.BigOperators.Ring.Finset
import Mathlib.Algebra.Order.BigOperators.Group.Finset
import Mathlib.Tactic.Ring

open Finset

namespace Zeta

/-- Limb i of a in base B. -/
def limb (B a i : ℕ) : ℕ := a / B ^ i % B

/-- A number below B^n is the sum of its first n base-B limbs. -/
theorem sum_limbs (B : ℕ) (hB : 0 < B) :
    ∀ (n a : ℕ), a < B ^ n → ∑ i ∈ range n, limb B a i * B ^ i = a := by
  intro n
  induction n with
  | zero =>
    intro a ha
    simp at ha
    simp [ha]
  | succ n ih =>
    intro a ha
    have hdiv : a / B < B ^ n := by
      rw [Nat.div_lt_iff_lt_mul hB, ← pow_succ]
      exact ha
    rw [sum_range_succ']
    have hshift : ∀ i ∈ range n, limb B a (i + 1) * B ^ (i + 1) =
        B * (limb B (a / B) i * B ^ i) := by
      intro i _
      simp only [limb, pow_succ, Nat.div_div_eq_div_mul, mul_comm (B ^ i) B]
      ring
    rw [sum_congr rfl hshift, ← mul_sum, ih (a / B) hdiv]
    simp only [limb, pow_zero, Nat.div_one, mul_one]
    exact Nat.div_add_mod a B

/-- Schoolbook multiplication: the product is the sum of the shifted limb
products. -/
theorem schoolbook (B : ℕ) (hB : 0 < B) (n a b : ℕ) (ha : a < B ^ n) (hb : b < B ^ n) :
    a * b = ∑ i ∈ range n, ∑ j ∈ range n, limb B a i * limb B b j * B ^ (i + j) := by
  conv_lhs => rw [← sum_limbs B hB n a ha, ← sum_limbs B hB n b hb]
  rw [sum_mul_sum]
  refine sum_congr rfl fun i _ => sum_congr rfl fun j _ => ?_
  rw [pow_add]
  ring

/-- The product fits in 2n limbs, so the 2 * WIDTH-bit adder tree, which
computes the sum modulo B^(2n), returns it exactly. -/
theorem schoolbook_mod (B : ℕ) (hB : 0 < B) (n a b : ℕ) (ha : a < B ^ n) (hb : b < B ^ n) :
    (∑ i ∈ range n, ∑ j ∈ range n, limb B a i * limb B b j * B ^ (i + j)) % B ^ (2 * n) =
      a * b := by
  rw [← schoolbook B hB n a b ha hb]
  apply Nat.mod_eq_of_lt
  calc a * b < B ^ n * B ^ n := Nat.mul_lt_mul'' ha hb
    _ = B ^ (2 * n) := by rw [← pow_add, two_mul]

end Zeta
