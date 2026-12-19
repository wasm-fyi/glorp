{.push checks: off.}

import eos
import scenarios

var gQuantBuf: array[max(N1D * 4, CELLS2D * 4), uint32]

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc quantizeF32(v: float32): uint32 {.inline.} =
  var clean = v
  if clean == 0.0'f32: clean = 0.0'f32
  let c = clampF(clean, -2048.0'f32, 2048.0'f32)
  cast[uint32](int32(c * 2048.0'f32))

# Vectorizable 4-lane accumulator across quantized fields
proc simdMixQuant(n: int32): uint64 =
  var l0: uint32 = 0x9e3779b9'u32
  var l1: uint32 = 0x85ebca6b'u32
  var l2: uint32 = 0xc2b2ae35'u32
  var l3: uint32 = 0x27d4eb2f'u32
  var i: int32 = 0
  while i + 3 < n:
    l0 = (l0 + gQuantBuf[i]) xor 0x165667b1'u32
    l1 = (l1 + gQuantBuf[i + 1]) xor 0x9e3779b9'u32
    l2 = (l2 + gQuantBuf[i + 2]) xor 0x7f4a7c15'u32
    l3 = (l3 + gQuantBuf[i + 3]) xor 0xbf58476d'u32
    i += 4
  (uint64(l0 xor l2) shl 32) or uint64(l1 xor l3)

proc benchmark*(): uint64 {.exportc.} =
  glorpHeapReset()
  var h: uint64 = 14695981039346656037'u64

  # 1. Run 4 classic 1D shock-tube & blast-wave benchmarks
  let stepCounts = [90'i32, 70'i32, 80'i32, 110'i32]
  for k in 0'i32 ..< 4'i32:
    initTube1D(gTube, k)
    var mass0 = 0.0'f32
    for i in 0 ..< N1D: mass0 += gTube.u[i].rho * gTube.dx

    var simTime = 0.0'f32
    for s in 0 ..< stepCounts[k]:
      simTime += stepTube1D(gTube, 0.45'f32)

    var mass1 = 0.0'f32
    for i in 0 ..< N1D:
      let w = consToPrim(gTube.u[i])
      if w.rho <= 0.0'f32 or w.p <= 0.0'f32:
        return 0xDEAD1000'u64 or uint64(k)
      mass1 += gTube.u[i].rho * gTube.dx
      let base = i * 4
      gQuantBuf[base] = quantizeF32(w.rho)
      gQuantBuf[base + 1] = quantizeF32(w.u)
      gQuantBuf[base + 2] = quantizeF32(w.p)
      gQuantBuf[base + 3] = quantizeF32(gTube.u[i].energy)

    # Reflecting Woodward-Colella tube must conserve total mass strictly
    if k == 3 and fabsf(mass1 - mass0) > 1e-3'f32:
      return 0xDEAD2003'u64

    let xxh = xxh64(addr gQuantBuf[0], csize_t(N1D * 4 * 4), uint64(k) + 0x517cc1b7'u64)
    h = fnv1a64(h, xxh)
    h = fnv1a64(h, simdMixQuant(int32(N1D * 4)))
    h = fnv1a64(h, uint64(quantizeF32(simTime * 100.0'f32)))

  # 2. Run 2D Strang-split cylindrical detonation + shock-bubble interaction
  initGrid2D(gGrid2D)
  var mass2d0 = 0.0'f32
  for i in 0 ..< CELLS2D: mass2d0 += gGrid2D.u[i].rho

  var simTime2d = 0.0'f32
  for s in 0 ..< 28:
    simTime2d += stepGrid2D(gGrid2D, 0.42'f32)

  var mass2d1 = 0.0'f32
  for i in 0 ..< CELLS2D:
    let w = consToPrim(gGrid2D.u[i])
    if w.rho <= 0.0'f32 or w.p <= 0.0'f32:
      return 0xDEAD3001'u64
    mass2d1 += gGrid2D.u[i].rho
    let base = i * 4
    gQuantBuf[base] = quantizeF32(w.rho)
    gQuantBuf[base + 1] = quantizeF32(w.u)
    gQuantBuf[base + 2] = quantizeF32(w.v)
    gQuantBuf[base + 3] = quantizeF32(w.p)

  if fabsf(mass2d1 - mass2d0) / mass2d0 > 1e-3'f32:
    return 0xDEAD3002'u64

  let xxh2d = xxh64(addr gQuantBuf[0], csize_t(CELLS2D * 4 * 4), 0x9e3779b97f4a7c15'u64)
  h = fnv1a64(h, xxh2d)
  h = fnv1a64(h, simdMixQuant(int32(CELLS2D * 4)))
  h = fnv1a64(h, uint64(quantizeF32(simTime2d * 100.0'f32)))

  h
