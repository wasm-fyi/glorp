import types
import grid_pyramid
import csm_search

var gWs: CsmWorkspace

proc mix64(h, v: uint64): uint64 {.inline.} =
  var x = h xor v
  x = x * 1099511628211'u64
  x = x xor (x shr 33)
  result = x

proc quantMix(h: uint64; v: float32; scale: float64): uint64 {.inline.} =
  let q = int64(float64(v) * scale + (if v >= 0.0'f32: 0.5'f64 else: -0.5'f64))
  result = mix64(h, cast[uint64](q))

# Verify multi-resolution upper-bound admissibility and exact match against exhaustive brute force.
proc verifyCsmInvariants(): uint64 =
  buildEnvironmentMap(gWs.pyr)
  buildLikelihoodPyramid(gWs.pyr)

  # 1. Verify max-pooled pyramid upper-bound property on L0 -> L1 -> L2
  for y in 0'i32 ..< 128'i32:
    for x in 0'i32 ..< 128'i32:
      let p1 = gWs.pyr.l1[y * 128 + x]
      let m00 = gWs.pyr.l0[(y * 2) * 256 + (x * 2)]
      let m01 = gWs.pyr.l0[(y * 2) * 256 + (x * 2 + 1)]
      let m10 = gWs.pyr.l0[(y * 2 + 1) * 256 + (x * 2)]
      let m11 = gWs.pyr.l0[(y * 2 + 1) * 256 + (x * 2 + 1)]
      let mx = max(max(m00, m01), max(m10, m11))
      if p1 != mx:
        return 0xDEAD0001'u64

  # 2. Verify BnB returns exact same optimal score as brute-force Level-0 scan on local 32x32 window
  generateSyntheticScan(gWs.pyr, 128.0'f32, 128.0'f32, 0.35'f32, gWs.scan, 0x13579BDF'u32)
  if gWs.scan.count < 80:
    return 0xDEAD0002'u64

  let bnb = branchAndBoundMatch(gWs, 120, 122, 0.32'f32, 16, 0.12'f32, 9)

  var bruteBest = -1'i32
  precomputeRotatedScans(gWs, 0.32'f32, 0.12'f32, 9)
  for a in 0'i32 ..< 9'i32:
    for ry in 96'i32 ..< 144'i32:
      for rx in 96'i32 ..< 144'i32:
        let s = scoreAtLevel(gWs, 0, a, rx, ry)
        if s > bruteBest:
          bruteBest = s

  # Note: BnB search window [104..136] contains the true peak at (128, 128), so scores must match!
  if bnb.score != bruteBest:
    return 0xDEAD0003'u64

  result = 0'u64

proc benchmark*(): uint64 {.exportc, cdecl.} =
  let err = verifyCsmInvariants()
  if err != 0'u64:
    return err

  buildEnvironmentMap(gWs.pyr)
  buildLikelihoodPyramid(gWs.pyr)

  # Four challenging robot poses with large initial pose perturbations (+-1.4m, +-28 deg)
  const TestPoses: array[4, tuple[gtX, gtY, gtTh, offX, offY, offTh: float32]] = [
    (62.0'f32, 112.0'f32, 0.42'f32, -22.0'f32, 19.0'f32, -0.34'f32),
    (128.0'f32, 132.0'f32, -0.75'f32, 24.0'f32, -18.0'f32, 0.41'f32),
    (192.0'f32, 108.0'f32, 1.85'f32, -16.0'f32, -24.0'f32, -0.29'f32),
    (126.0'f32, 205.0'f32, -2.10'f32, 20.0'f32, 15.0'f32, 0.36'f32),
  ]

  var digest = 14695981039346656037'u64

  for idx in 0 ..< 4:
    let tp = TestPoses[idx]
    let seed = 0x9E3779B9'u32 xor uint32((idx + 1) * 2654435761)
    generateSyntheticScan(gWs.pyr, tp.gtX, tp.gtY, tp.gtTh, gWs.scan, seed)

    let initX = int32(tp.gtX + tp.offX)
    let initY = int32(tp.gtY + tp.offY)
    let initTh = tp.gtTh + tp.offTh

    # Global BnB search over +-34 cells (+-1.7m) and +-0.52 rad (+-30 deg) with 53 angle slices
    let matched = branchAndBoundMatch(gWs, initX, initY, initTh, 34, 0.52'f32, 53)

    let gtXM = tp.gtX * MapRes
    let gtYM = tp.gtY * MapRes
    let dx = matched.x - gtXM
    let dy = matched.y - gtYM
    let errDistSq = dx * dx + dy * dy
    if errDistSq > (0.16'f32 * 0.16'f32):
      return 0xDEAD0010'u64 + uint64(idx)

    digest = quantMix(digest, matched.x, 1000.0'f64)
    digest = quantMix(digest, matched.y, 1000.0'f64)
    digest = quantMix(digest, matched.theta, 10000.0'f64)
    digest = mix64(digest, uint64(matched.score))
    digest = mix64(digest, uint64(matched.nodesPopped))
    digest = mix64(digest, uint64(matched.leafEvaluated))

  result = digest
