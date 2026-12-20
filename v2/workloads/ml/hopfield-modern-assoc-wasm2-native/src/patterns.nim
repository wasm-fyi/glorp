{.push checks: off.}

import hopfield_math
import hopfield_net

proc populatePrototypeBank*(net: var ModernHopfield, m, d: int, seed: uint64) =
  var rng = seed
  # Construct quasi-orthogonal normalized patterns with structured block signatures
  for i in 0 ..< m:
    let base = i * d
    var sq = 0.0
    for j in 0 ..< d:
      # Hadamard-like parity + Gaussian jitter so patterns are well separated on the sphere
      let parity = if (((i * 7 + j) xor (i and j)) and 1) == 0: 0.65 else: -0.65
      let v = parity + 0.55 * nextNormal(rng)
      net.patterns[base + j] = v
      sq += v * v
    let scale = cSqrt(float64(d)) / cSqrt(if sq > 1e-12: sq else: 1e-12)
    for j in 0 ..< d:
      net.patterns[base + j] *= scale
  net.initBank(m, d)

proc makeNoisyProbe*(
  net: ModernHopfield,
  patIdx: int,
  xi: var array[MaxD, float64],
  noiseSigma: float64,
  maskFraction: float64,
  rng: var uint64
) =
  let d = net.d
  let base = patIdx * d
  for j in 0 ..< d:
    if nextUniform(rng) < maskFraction:
      xi[j] = 0.0
    else:
      xi[j] = net.patterns[base + j] + noiseSigma * nextNormal(rng)
