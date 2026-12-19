{.push checks: off.}

import grid
import solver

var gGrid: FhnGrid

proc f64Bits(x: float64): uint64 {.inline.} =
  cast[ptr uint64](unsafeAddr x)[]

proc fnv1a64U64(h: uint64; v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = acc xor ((v shr (s * 8)) and 0xff'u64)
    acc *= 1099511628211'u64
  acc

proc absF64(x: float64): float64 {.inline.} =
  if x < 0.0: -x else: x

proc isFiniteF64(x: float64): bool {.inline.} =
  let bits = f64Bits(x)
  (bits and 0x7ff0_0000_0000_0000'u64) != 0x7ff0_0000_0000_0000'u64

proc verifyEquilibriumAndWave(p: FhnParams): bool =
  initGrid(gGrid, p)
  # 1. Resting fixed point must remain invariant
  for _ in 0 ..< 12:
    stepHeun(gGrid, p)
  for i in 0 ..< GridCells:
    if absF64(gGrid.u0[i] - gGrid.uStar) > 1e-11:
      return false
    if absF64(gGrid.v0[i] - gGrid.vStar) > 1e-11:
      return false

  # 2. Planar S1 wave propagation must raise peak voltage above 1.0
  exciteRect(gGrid, 0, 0, 6, GridN, 1.4, gGrid.vStar)
  for _ in 0 ..< 40:
    stepHeun(gGrid, p)
  let st = computeStats(gGrid)
  if (not isFiniteF64(st.maxU)) or st.maxU < 1.0 or st.excitedCells == 0'u32:
    return false
  true

proc runSpiralExperiment(p: FhnParams; s1Steps, s2Steps: int; s2Val: float64; checksum: var uint64): bool =
  initGrid(gGrid, p)

  # S1 planar stimulus along left edge
  exciteRect(gGrid, 0, 0, 6, GridN, 1.5, gGrid.vStar)
  for _ in 0 ..< s1Steps:
    stepHeun(gGrid, p)

  # S2 cross-field stimulus in lower-left quadrant to initiate spiral wave rotation
  exciteRect(gGrid, 0, 0, GridN div 2, GridN div 2, s2Val, gGrid.vStar - 0.15)
  for step in 0 ..< s2Steps:
    stepHeun(gGrid, p)
    if (step and 31) == 31:
      let st = computeStats(gGrid)
      if not (isFiniteF64(st.l2U) and isFiniteF64(st.l2V)):
        return false
      checksum = fnv1a64U64(checksum, uint64(st.tipsDetected))
      checksum = fnv1a64U64(checksum, uint64(st.excitedCells))
      checksum = fnv1a64U64(checksum, f64Bits(st.l2U))

  let finalSt = computeStats(gGrid)
  if not (isFiniteF64(finalSt.minU) and isFiniteF64(finalSt.maxU)):
    return false
  checksum = fnv1a64U64(checksum, f64Bits(finalSt.minU))
  checksum = fnv1a64U64(checksum, f64Bits(finalSt.maxU))
  checksum = fnv1a64U64(checksum, f64Bits(finalSt.l2V))

  for y in countup(0, GridN - 1, 4):
    for x in countup(0, GridN - 1, 4):
      let k = idx(x, y)
      checksum = fnv1a64U64(checksum, f64Bits(gGrid.u0[k]))
      checksum = fnv1a64U64(checksum, f64Bits(gGrid.v0[k]))
  true

proc benchmark*(): uint64 {.exportc.} =
  let p1 = FhnParams(
    du: 1.0,
    dv: 0.12,
    a: 0.70,
    b: 0.80,
    eps: 0.08,
    dx: 1.0,
    dt: 0.14
  )
  if not verifyEquilibriumAndWave(p1):
    return 0xDEAD0001'u64

  var checksum = 14695981039346656037'u64
  if not runSpiralExperiment(p1, 90, 220, 1.45, checksum):
    return 0xDEAD0002'u64

  let p2 = FhnParams(
    du: 1.15,
    dv: 0.15,
    a: 0.65,
    b: 0.78,
    eps: 0.09,
    dx: 1.0,
    dt: 0.13
  )
  if not runSpiralExperiment(p2, 80, 180, 1.35, checksum):
    return 0xDEAD0003'u64

  checksum
