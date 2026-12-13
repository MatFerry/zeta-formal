"""Ball-arithmetic check of the lift table of Assume 2 (xi column).

G(s) = (1/2) s (s-1) pi^(-s/2) Gamma(s/2), xi = G * zeta.  For 1/2 <= s0 < sigma <= 1:
    log|G(sigma+it)| - log|G(s0+it)| = integral of D(u, t) du over [s0, sigma],
    D(u, t) = d/du log|G(u+it)| = Re(1/s + 1/(s-1)) - (1/2) log pi + (1/2) Re psi(s/2).
So |G(sigma+it)| / |G(s0+it)| <= exp(max(D, 0) (sigma - s0)) <= exp(max(D, 0) / 2).
The script bounds R(T) = sup over 10 <= t <= T, 1/2 <= u <= 1 of exp(max(D,0)/2) and
checks R(T) < 2^L at the cutoffs of XI_LIFT_MIN.  No monotonicity of |G| is used.

Arb's complex digamma overestimates badly on wide input balls, so D is evaluated
only at exact cell centres (tight balls) and the rest of each cell is covered by a
Lipschitz bound proved by hand:
  psi'(z) = sum_{n>=0} 1/(z+n)^2, and for z = x + iy with x > 0, y > 0, the terms
  1/((x+n)^2+y^2) decrease in n, so |psi'(z)| <= 1/y^2 + integral_0^oo dv/(v^2+y^2)
  = 1/y^2 + pi/(2y).  With z = s/2 (y = t/2) each partial derivative of
  (1/2) Re psi(s/2) is at most |psi'(s/2)|/4 <= 1/t^2 + pi/(4t).  Each partial of
  Re(1/s + 1/(s-1)) is at most 1/|s|^2 + 1/|s-1|^2 <= 2/t^2.  So on a cell with
  t >= t_lo, |dD/du|, |dD/dt| <= L(t_lo) = 3/t_lo^2 + pi/(4 t_lo), and
  sup over the cell of D <= D(centre) + L(t_lo) (du + dt), du, dt bounds on the
  distance from the centre.

Run with the project venv (python-flint): .venv/bin/python -I
formal/em_compositional/xi_lift_cert.py. Exit status 0 when every cutoff holds.
The values it prints are quoted in the comment of a_xi_monotone_column in
e2e/zeta_em_e2e.sv; the closed form at the end is only for comparison.
"""
import math
import sys
from flint import arb, acb, ctx

ctx.prec = 128
EPS = 2.0 ** -11          # relative width of a t cell
U_CELLS = 16              # cells across u in [1/2, 1]
T_MIN = 10.0
CUTOFFS = [  # (T_HI raw Q16.16, lift L)
    (0x0060_0000, 1),
    (0x0600_0000, 2),
    (0x6000_0000, 3),
    (0x7FFF_FFFF, 4),
]
HALF_LOG_PI = arb.pi().log() / 2
DU = arb(0.5) / (2 * U_CELLS)                                       # half width in u
U_CENTRES = [arb(0.5) + (2 * k + 1) * DU for k in range(U_CELLS)]   # exact binary values


def d_at(u, t):
    s = acb(u, t)
    return (1 / s + 1 / (s - 1)).real - HALF_LOG_PI + (s / 2).digamma().real / 2


def cell_r_upper(a, b):
    """Upper bound of exp(max(D,0)/2) on [1/2,1] x [a,b]; a, b exact floats."""
    # t_c is (a+b)/2 rounded to a float; b - a is exact (Sterbenz, b <= 2a), and
    # |t - t_c| <= (b-a)/2 + one rounding <= b - a on the cell, so dt = b - a.
    t_c = arb((a + b) / 2)
    dt = arb(b - a)
    ta = arb(a)
    lip = 3 / ta ** 2 + arb.pi() / (4 * ta)
    pad = lip * (DU + dt)
    worst = None
    for u in U_CENTRES:
        d = d_at(u, t_c) + pad
        hi = d.mid() + d.rad()
        hi = hi if worst is None else max(hi, worst)
        worst = hi
    worst = max(worst, arb(0))
    r = (arb(worst) / 2).exp()
    # Round the upper end up when it becomes a float.
    return math.nextafter(float(r.mid() + r.rad()), math.inf), float(worst)


ok = True
a = T_MIN
worst_r = 0.0
pieces = 0
for raw, lift in CUTOFFS:
    t_cut = raw / 65536.0
    while a < t_cut:
        b = min(a * (1 + EPS), t_cut)
        r, _ = cell_r_upper(a, b)
        worst_r = max(worst_r, r)
        a = b
        pieces += 1
    passed = worst_r < 2 ** lift
    ok &= passed
    print(f"T_HI <= 0x{raw:08x} (t <= {t_cut:10.4f}): R <= {worst_r:.6f} vs 2^{lift} = {2 ** lift:2d}"
          f"  {'OK' if passed else 'FAIL'}  (margin {2 ** lift / worst_r - 1:.3%})")

print(f"{pieces} t cells x {U_CELLS} u cells, prec {ctx.prec} bits, t cell width {EPS:.2e} relative")
for raw, _ in CUTOFFS:
    t = arb(raw) / 65536
    v = (t / (2 * arb.pi())) ** arb(0.25) * (arb(0.62) / t ** 2).exp()
    print(f"closed form (t/2pi)^(1/4) exp(0.62/t^2) at t = {float(t):10.4f}: {float(v.mid()):.6f}")
sys.exit(0 if ok else 1)
