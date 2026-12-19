import kll

proc glorp_heap_reset() {.importc.}
proc kll_simd_minmax_f32(data: ptr float32, n: uint32, outMin, outMax: ptr float32) {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc f32Bits(x: float32): uint32 {.inline.} =
  cast[uint32](x)

proc xorshift64(s: var uint64): uint64 {.inline.} =
  var x = s
  x = x xor (x shl 13)
  x = x xor (x shr 7)
  x = x xor (x shl 17)
  s = x
  x

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  const N = 8192
  var raw = newSeq[float32](N)
  var rng = 0x517CC1B727220A95'u64

  for i in 0 ..< N:
    rng = xorshift64(rng)
    if (i and 1) == 0:
      # Heavy-tailed latency distribution (Pareto-like)
      let u = float32((rng and 0xFFFF'u64) + 1'u64) / 65536.0'f32
      raw[i] = 1.0'f32 / (u * u * 0.5'f32 + 0.02'f32)
    else:
      # Bimodal clustered values around 25.0 and 120.0
      let sum4 = float32((rng and 0xFF'u64) + ((rng shr 8) and 0xFF'u64) +
                         ((rng shr 16) and 0xFF'u64) + ((rng shr 24) and 0xFF'u64)) / 1020.0'f32
      let base = if ((rng shr 32) and 1'u64) == 0'u64: 25.0'f32 else: 120.0'f32
      raw[i] = base + (sum4 - 0.5'f32) * 30.0'f32

  var sMin = 0.0'f32
  var sMax = 0.0'f32
  kll_simd_minmax_f32(addr raw[0], uint32(N), addr sMin, addr sMax)

  # Build two partitioned KLL sketches (k = 160) and merge them
  var skA = newKllSketch(160, 0xCAFE123456789ABC'u64)
  var skB = newKllSketch(160, 0x13579BDF2468ACE0'u64)
  for i in 0 ..< N div 2:
    skA.update(raw[i])
  for i in N div 2 ..< N:
    skB.update(raw[i])
  skA.merge(skB)

  if skA.n != uint64(N):
    return 0xDEAD0001'u64
  if f32Bits(skA.minVal) != f32Bits(sMin) or f32Bits(skA.maxVal) != f32Bits(sMax):
    return 0xDEAD0002'u64

  # Sort exact ground truth array to verify KLL additive rank error bound
  var exact = raw
  sortF32(exact)

  let probes = [0.01, 0.10, 0.25, 0.50, 0.75, 0.90, 0.95, 0.99]
  var h = 14695981039346656037'u64
  h = fnv64(h, uint64(f32Bits(sMin)))
  h = fnv64(h, uint64(f32Bits(sMax)))
  h = fnv64(h, uint64(skA.levels.len))

  for idx, q in probes:
    let estVal = skA.quantile(q)
    let estRank = skA.rank(estVal)
    # Compute true rank of estVal in exact sorted array
    var trueCnt = 0
    for v in exact:
      if v <= estVal: inc trueCnt
    let trueRank = float64(trueCnt) / float64(N)
    let err = if trueRank > q: trueRank - q else: q - trueRank
    if err > 0.035:
      return 0xDEAD1000'u64 or uint64(idx)

    let rankErr = if estRank > trueRank: estRank - trueRank else: trueRank - estRank
    if rankErr > 0.035:
      return 0xDEAD2000'u64 or uint64(idx)

    h = fnv64(h, uint64(f32Bits(estVal)))
    h = fnv64(h, uint64(trueCnt))

  for lv in skA.levels:
    h = fnv64(h, uint64(lv.len))

  h
