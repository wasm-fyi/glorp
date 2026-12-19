import std/math

proc glorp_heap_reset*() {.importc: "glorp_heap_reset", cdecl.}
proc sg_convolve_c*(sig: ptr float64, n: cint, kern: ptr float64, half: cint, outBuf: ptr float64): uint64 {.importc: "sg_convolve_c", cdecl.}
proc sg_relaxed_hash_bytes*(buf: ptr uint8, len: cint, seed: uint64): uint64 {.importc: "sg_relaxed_hash_bytes", cdecl.}

const
  MAX_WIN* = 17
  MAX_DEG* = 6
  SPEC_LEN* = 512

type
  SgKernel* = object
    half*: int
    order*: int
    deriv*: int
    weights*: array[MAX_WIN, float64]

proc computeSavitzkyGolayKernel*(half: int, polyOrder: int, derivOrder: int): SgKernel =
  ## Builds Vandermonde design matrix J_{i,k} = i^k and solves normal equations
  ## (J^T J) c = e_d * d! for least-squares Savitzky-Golay filter weights.
  result.half = half
  result.order = polyOrder
  result.deriv = derivOrder
  let m = polyOrder + 1
  let win = 2 * half + 1

  var ata: array[MAX_DEG, array[MAX_DEG, float64]]
  var inv: array[MAX_DEG, array[MAX_DEG, float64]]

  for r in 0 ..< m:
    for c in 0 ..< m:
      ata[r][c] = 0.0
      inv[r][c] = if r == c: 1.0 else: 0.0

  for i in -half .. half:
    let fi = float64(i)
    var pwr: array[MAX_DEG, float64]
    pwr[0] = 1.0
    for k in 1 ..< m:
      pwr[k] = pwr[k - 1] * fi
    for r in 0 ..< m:
      for c in 0 ..< m:
        ata[r][c] += pwr[r] * pwr[c]

  # Gauss-Jordan inversion of symmetric positive-definite normal matrix (J^T J)
  for col in 0 ..< m:
    var piv = col
    var best = abs(ata[col][col])
    for r in (col + 1) ..< m:
      if abs(ata[r][col]) > best:
        best = abs(ata[r][col])
        piv = r
    if piv != col:
      for c in 0 ..< m:
        swap(ata[col][c], ata[piv][c])
        swap(inv[col][c], inv[piv][c])

    let diag = ata[col][col]
    for c in 0 ..< m:
      ata[col][c] /= diag
      inv[col][c] /= diag

    for r in 0 ..< m:
      if r != col:
        let fac = ata[r][col]
        if fac != 0.0:
          for c in 0 ..< m:
            ata[r][c] -= fac * ata[col][c]
            inv[r][c] -= fac * inv[col][c]

  var fact = 1.0
  for d in 2 .. derivOrder:
    fact *= float64(d)

  # Weight w_i = d! * sum_{k=0}^{p} (J^T J)^{-1}_{derivOrder, k} * i^k
  for idx in 0 ..< win:
    let fi = float64(idx - half)
    var ik = 1.0
    var w = 0.0
    for k in 0 ..< m:
      w += inv[derivOrder][k] * ik
      ik *= fi
    result.weights[idx] = w * fact

proc verifyKernelMoments*(k: SgKernel): float64 =
  ## Verifies exact polynomial moment condition: sum_i w_i * i^q == d! * delta_{q, d}
  var maxErr = 0.0
  let win = 2 * k.half + 1
  var fact = 1.0
  for d in 2 .. k.deriv:
    fact *= float64(d)
  for q in 0 .. k.order:
    var moment = 0.0
    for idx in 0 ..< win:
      let fi = float64(idx - k.half)
      var iq = 1.0
      for p in 0 ..< q:
        iq *= fi
      moment += k.weights[idx] * iq
    let target = if q == k.deriv: fact else: 0.0
    let e = abs(moment - target)
    if e > maxErr:
      maxErr = e
  maxErr

proc synthesizeSpectrum*(seed: uint64, cleanOut: var array[SPEC_LEN, float64], noisyOut: var array[SPEC_LEN, float64]) =
  ## Generates a 512-sample Raman/IR spectrum with 6 overlapping Lorentzian/Gaussian bands,
  ## polynomial fluorescence baseline, and deterministic Box-Muller pseudo-noise.
  const centers = [68.0, 134.0, 182.0, 249.0, 326.0, 418.0]
  const amps = [1.85, 3.40, 2.15, 4.10, 2.75, 3.10]
  const widths = [7.5, 9.0, 6.0, 11.0, 8.5, 10.0]

  var rng = seed
  for i in 0 ..< SPEC_LEN:
    let x = float64(i)
    let xn = x / float64(SPEC_LEN)
    var val = 0.35 + 0.45 * xn - 0.18 * xn * xn
    for p in 0 ..< 6:
      let dx = (x - centers[p]) / widths[p]
      if (p and 1) == 0:
        # Lorentzian band
        val += amps[p] / (1.0 + dx * dx)
      else:
        # Gaussian band
        val += amps[p] * exp(-0.5 * dx * dx)
    cleanOut[i] = val

    # Deterministic LCG pseudo-Gaussian noise (sum of 4 uniform deviates)
    var nsum = 0.0
    for k in 0 ..< 4:
      rng = rng * 6364136223846793005'u64 + 1442695040888963407'u64
      let u = float64((rng shr 32) and 0xFFFFFF'u64) / float64(0x1000000)
      nsum += (u - 0.5)
    noisyOut[i] = val + 0.085 * nsum
