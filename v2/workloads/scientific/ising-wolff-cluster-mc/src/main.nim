import wolff

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for _ in 0 ..< 8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  x

proc quantizeF64(x, scale: float64): uint64 {.inline.} =
  let s = x * scale
  let r = if s >= 0.0: int64(s + 0.5) else: int64(s - 0.5)
  cast[uint64](r)

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64

  const Tc = 2.269185314213022
  let temps = [2.12, Tc, 2.45]

  # Finite-size scaling across L=48 and L=96 near T_c
  for L in [48, 96]:
    var lat = initWolffLattice(L, 0x574F4C46465F3244'u64 xor uint64(L * 0x9E3779B9))
    let therm = if L == 48: 600 else: 800
    let samps = if L == 48: 400 else: 300
    for tIdx in 0 ..< temps.len:
      let rep = runWolffSweep(lat, temps[tIdx], therm, samps)
      if rep.meanClusterFrac <= 0.0 or rep.meanClusterFrac > 1.0:
        return 0xDEAD0001'u64
      # At T=2.12 < T_c, spontaneous magnetization |m| > 0.70; at T=2.45 > T_c, cluster frac is small
      if tIdx == 0 and rep.meanAbsM < 0.70:
        return 0xDEAD0002'u64
      if tIdx == 2 and rep.meanClusterFrac > 0.25:
        return 0xDEAD0003'u64

      h = fnv1a64(h, uint64(L))
      h = fnv1a64(h, rep.totalFlipped)
      h = fnv1a64(h, quantizeF64(rep.meanAbsM, 1.0e6))
      h = fnv1a64(h, quantizeF64(rep.meanE, 1.0e6))
      h = fnv1a64(h, quantizeF64(rep.meanClusterFrac, 1.0e6))
      h = fnv1a64(h, quantizeF64(rep.chi, 1.0e4))
      h = fnv1a64(h, quantizeF64(rep.cv, 1.0e4))
      h = fnv1a64(h, quantizeF64(rep.binderU4, 1.0e6))
      h = simd_hash_spins(addr lat.spins[0], cint(lat.nSpins), h)
  h
