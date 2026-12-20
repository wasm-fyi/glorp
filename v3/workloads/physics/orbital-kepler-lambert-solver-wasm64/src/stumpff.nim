{.push checks: off.}

import vec3

proc stumpffCS*(z: float64): tuple[c: float64, s: float64] =
  ## Evaluates Stumpff functions C(z) and S(z) cleanly across elliptic (z > 0),
  ## parabolic (|z| <= 1e-6), and hyperbolic (z < 0) regimes.
  if z > 1.0e-6:
    let sz = c_sqrt(z)
    result.c = (1.0 - c_cos(sz)) / z
    result.s = (sz - c_sin(sz)) / (z * sz)
  elif z < -1.0e-6:
    let sz = c_sqrt(-z)
    let ep = c_exp(sz)
    let em = 1.0 / ep
    let ch = 0.5 * (ep + em)
    let sh = 0.5 * (ep - em)
    result.c = (ch - 1.0) / (-z)
    result.s = (sh - sz) / ((-z) * sz)
  else:
    # Alternating Taylor series around z = 0
    var cSum = 0.5
    var sSum = 1.0 / 6.0
    var cTerm = 0.5
    var sTerm = 1.0 / 6.0
    for k in 1 .. 6:
      let kf = float64(2 * k)
      cTerm *= -z / ((kf + 1.0) * (kf + 2.0))
      sTerm *= -z / ((kf + 2.0) * (kf + 3.0))
      cSum += cTerm
      sSum += sTerm
    result.c = cSum
    result.s = sSum

proc stumpffDerivs*(z, c, s: float64): tuple[dc: float64, ds: float64] =
  ## Analytic derivatives C'(z) and S'(z) for Halley / Newton root-finding.
  if c_fabs(z) > 1.0e-5:
    let inv2z = 0.5 / z
    result.dc = inv2z * (1.0 - z * s - 2.0 * c)
    result.ds = inv2z * (c - 3.0 * s)
  else:
    # C'(z) = -1/4! + 2z/6! - 3z^2/8! + ...
    # S'(z) = -1/5! + 2z/7! - 3z^2/9! + ...
    result.dc = (-1.0 / 24.0) + z * ((2.0 / 720.0) - z * (3.0 / 40320.0))
    result.ds = (-1.0 / 120.0) + z * ((2.0 / 5040.0) - z * (3.0 / 362880.0))

{.pop.}
