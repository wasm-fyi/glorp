{.push checks: off.}

import nss

proc c_fabs(x: float64): float64 {.importc: "fabs", header: "<math.h>".}

proc fnv1a64u64(hIn, v: uint64): uint64 {.inline.} =
  var h = hIn
  for s in 0 ..< 8:
    let shift = uint64(s * 8)
    h = h xor ((v shr shift) and 0xff'u64)
    h *= 1099511628211'u64
  h

proc quantizeF64(x, scale: float64): uint64 {.inline.} =
  var v = x * scale
  if v > 1e15: v = 1e15
  elif v < -1e15: v = -1e15
  let rounded = if v >= 0.0: v + 0.5 else: v - 0.5
  cast[uint64](int64(rounded))

proc verifyNssInvariants(): bool =
  let p = NssParams(
    beta0: 0.048,
    beta1: -0.015,
    beta2: 0.022,
    beta3: -0.014,
    tau1: 1.6,
    tau2: 6.5
  )
  # 1. Zero-maturity limit: y(0) == f(0) == beta0 + beta1
  if c_fabs(spotRate(p, 0.0) - (p.beta0 + p.beta1)) > 1e-12:
    return false
  if c_fabs(forwardRate(p, 0.0) - (p.beta0 + p.beta1)) > 1e-12:
    return false

  # 2. Exact recovery of noiseless par yield curve
  var par: array[NUM_TENORS, float64]
  for i in 0 ..< NUM_TENORS:
    par[i] = parYield(p, TENORS[i])
  let rep = fitNssParYields(par)
  if rep.rmseBps > 0.2:
    return false
  true

proc benchmark*(): uint64 {.exportc.} =
  if not verifyNssInvariants():
    return 0xDEAD000400000001'u64

  # 6 sovereign Treasury par yield curves (in decimal rates):
  # 0: Normal upward-sloping curve
  # 1: Inverted policy-tightening curve
  # 2: Double-humped transition curve
  # 3: Ultra-low ZIRP steep curve
  # 4: High-inflation flat-to-inverted curve
  # 5: Bull steepener post-pivot curve
  let curves: array[6, array[NUM_TENORS, float64]] = [
    [0.0365, 0.0380, 0.0398, 0.0415, 0.0428, 0.0445, 0.0458, 0.0472, 0.0488, 0.0496, 0.0490],
    [0.0545, 0.0540, 0.0518, 0.0472, 0.0445, 0.0418, 0.0412, 0.0415, 0.0428, 0.0436, 0.0424],
    [0.0410, 0.0425, 0.0442, 0.0420, 0.0415, 0.0438, 0.0452, 0.0460, 0.0472, 0.0480, 0.0465],
    [0.0012, 0.0018, 0.0029, 0.0062, 0.0098, 0.0155, 0.0195, 0.0235, 0.0268, 0.0285, 0.0298],
    [0.0680, 0.0695, 0.0685, 0.0650, 0.0622, 0.0595, 0.0582, 0.0575, 0.0578, 0.0582, 0.0568],
    [0.0285, 0.0292, 0.0315, 0.0348, 0.0372, 0.0405, 0.0426, 0.0448, 0.0468, 0.0478, 0.0474]
  ]

  var checksum = 14695981039346656037'u64

  for cIdx in 0 ..< 6:
    let rep = fitNssParYields(curves[cIdx])
    checksum = fnv1a64u64(checksum, quantizeF64(rep.rmseBps, 1e4))
    checksum = fnv1a64u64(checksum, quantizeF64(rep.maxErrBps, 1e4))
    checksum = fnv1a64u64(checksum, quantizeF64(rep.params.beta0, 1e7))
    checksum = fnv1a64u64(checksum, quantizeF64(rep.params.beta1, 1e7))
    checksum = fnv1a64u64(checksum, quantizeF64(rep.params.beta2, 1e7))
    checksum = fnv1a64u64(checksum, quantizeF64(rep.params.beta3, 1e7))
    checksum = fnv1a64u64(checksum, quantizeF64(rep.fwd1Y, 1e7))
    checksum = fnv1a64u64(checksum, quantizeF64(rep.fwd5Y, 1e7))
    checksum = fnv1a64u64(checksum, quantizeF64(rep.fwd10Y, 1e7))
    checksum = fnv1a64u64(checksum, quantizeF64(rep.fwd30Y, 1e7))

    # Extract dense zero-coupon & instantaneous forward curve across 20 maturities (0.5Y..30Y)
    for m in 1 .. 20:
      let t = 0.5 * float64(m) + (if m > 10: float64(m - 10) * 1.5 else: 0.0)
      let z = spotRate(rep.params, t)
      let f = forwardRate(rep.params, t)
      let df = discountFactor(rep.params, t)
      checksum = fnv1a64u64(checksum, quantizeF64(z, 1e7))
      checksum = fnv1a64u64(checksum, quantizeF64(f, 1e7))
      checksum = fnv1a64u64(checksum, quantizeF64(df, 1e7))

  checksum
