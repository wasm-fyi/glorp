{.push checks: off.}

import field
import solver

var
  gGrid: ShearGrid
  gQuant: array[CELLS * 4, uint32]

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc quantizeF32(v: float32): uint32 {.inline.} =
  var clean = v
  if clean == 0.0'f32: clean = 0.0'f32
  let c = clampF(clean, -256.0'f32, 256.0'f32)
  cast[uint32](int32(c * 4096.0'f32))

# Vectorizable 4-lane SIMD digest over quantized fields
proc simdMixDigest(n: int32): uint64 =
  var l0: uint32 = 0x12345678'u32
  var l1: uint32 = 0x9e3779b9'u32
  var l2: uint32 = 0xbf58476d'u32
  var l3: uint32 = 0x94d049bb'u32
  var i: int32 = 0
  while i + 3 < n:
    l0 = (l0 + gQuant[i]) xor 0x27d4eb2f'u32
    l1 = (l1 + gQuant[i + 1]) xor 0x85ebca6b'u32
    l2 = (l2 + gQuant[i + 2]) xor 0xc2b2ae35'u32
    l3 = (l3 + gQuant[i + 3]) xor 0x165667b1'u32
    i += 4
  (uint64(l0 xor l2) shl 32) or uint64(l1 xor l3)

proc benchmark*(): uint64 {.exportc.} =
  glorpHeapReset()
  var h: uint64 = 14695981039346656037'u64

  # Regime 1: Low Richardson number (Ri = 0.04, vigorous 2-mode cat's-eye vortex rollup)
  # Regime 2: Higher Richardson number (Ri = 0.22, stratified 3-mode shear billows)
  let riList = [0.04'f32, 0.22'f32]
  let modes = [2'i32, 3'i32]

  for r in 0 ..< 2:
    initShearLayer(gGrid, riList[r], modes[r])
    let d0 = computeShearDiagnostics(gGrid)

    for step in 0 ..< 40:
      stepKelvinHelmholtz(gGrid)
      if (step and 7) == 7:
        let d = computeShearDiagnostics(gGrid)
        h = fnv1a64(h, uint64(quantizeF32(d.enstrophy)))
        h = fnv1a64(h, uint64(quantizeF32(d.kineticEnergy)))
        h = fnv1a64(h, uint64(quantizeF32(d.tracerVariance * 100.0'f32)))

    let dEnd = computeShearDiagnostics(gGrid)
    if dEnd.enstrophy <= 0.1'f32 or dEnd.maxVorticity < 1.0'f32 or dEnd.kineticEnergy > 2.0'f32 * d0.kineticEnergy:
      return 0xDEAD1000'u64 or uint64(r)

    for idx in 0 ..< CELLS:
      let base = idx * 4
      gQuant[base] = quantizeF32(gGrid.u[idx])
      gQuant[base + 1] = quantizeF32(gGrid.v[idx])
      gQuant[base + 2] = quantizeF32(gGrid.vort[idx])
      gQuant[base + 3] = quantizeF32(gGrid.tracer[idx])

    let xxh = xxh64(addr gQuant[0], csize_t(CELLS * 4 * 4), uint64(r) + 0x517cc1b7'u64)
    h = fnv1a64(h, xxh)
    h = fnv1a64(h, simdMixDigest(int32(CELLS * 4)))

  h
