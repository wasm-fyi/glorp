## AV1 Self-Guided Restoration (SGR) dual-radius box-filter & reconstruction pass.
import types, integral

proc sgr_gate_variance_hinted*(v: int64, thresh: int64): int32 {.importc, cdecl.}
proc sgr_blend_unit_relaxed*(
  srcPtr: ptr uint8,
  srcStride: cint,
  flt0Ptr: ptr int32,
  flt1Ptr: ptr int32,
  dstPtr: ptr uint8,
  dstStride: cint,
  w0: cint,
  w1: cint,
  unitSize: cint
) {.importc, cdecl.}

proc boxFilterGuidancePass*(
  ws: var SgrBuffers,
  r: int,
  s: int32
) =
  ## Computes local guidance weights (aMap, bMap) across the (UNIT_SIZE + 2) interior ring
  ## using integral-image box sums of radius r in {1, 2}.
  let n = int32((2 * r + 1) * (2 * r + 1))
  let recip = if r == 2: RECIP_5X5 else: RECIP_3X3
  let halfRecip = 1'u32 shl (SGRPROJ_RECIP_BITS - 1)

  # Map (y, x) in [-1 .. UNIT_SIZE] -> integral coordinates (cy = PAD + 1 + y, cx = PAD + 1 + x)
  for y in -1 .. UNIT_SIZE:
    let cy = PAD + 1 + y
    let mapRow = (y + PAD) * UNIT_STRIDE
    for x in -1 .. UNIT_SIZE:
      let cx = PAD + 1 + x
      var bSum: int32 = 0
      var bSq: uint32 = 0'u32
      boxSumRect(ws.intSum, ws.intSq, cx, cy, r, bSum, bSq)

      let a = uint64(bSum)
      # Variance scaled by n^2: p = n * sum(x^2) - (sum x)^2
      let n64 = uint64(n)
      let term1 = n64 * uint64(bSq)
      let term2 = a * a
      let p = if term1 > term2: int64(term1 - term2) else: 0'i64
      # Wasm 3.0 branch-hinted variance edge/flat gate
      let isEdge = sgr_gate_variance_hinted(p, int64(n64 * 900'u64))
      let zScaled =
        if isEdge != 0:
          ((uint64(p) * uint64(s) + (1'u64 shl (SGRPROJ_MTABLE_BITS - 1))) shr SGRPROJ_MTABLE_BITS)
        else:
          ((uint64(p) * uint64(s)) shr SGRPROJ_MTABLE_BITS)

      let z = if zScaled >= 255'u64: 255 else: int(zScaled)
      let bVal = SGR_X_BY_X[z] # f in [1..255]
      let oneMinusF = uint32(256 - int(bVal))
      let meanQ = (uint32(a) * recip + halfRecip) shr SGRPROJ_RECIP_BITS
      let aVal = uint16((oneMinusF * meanQ + 128'u32) shr 8)

      ws.bMap[mapRow + (x + PAD)] = bVal
      ws.aMap[mapRow + (x + PAD)] = aVal

proc reconstructUnit*(
  ws: var SgrBuffers,
  ux, uy: int,
  r: int,
  s: int32,
  fltOut: var openArray[int32]
) =
  if r == 0:
    for y in 0 ..< UNIT_SIZE:
      let srcRow = (uy + y + PAD) * STRIDE + (ux + PAD)
      let dstRow = y * UNIT_SIZE
      for x in 0 ..< UNIT_SIZE:
        fltOut[dstRow + x] = int32(ws.src[srcRow + x]) shl SGRPROJ_RST_BITS
    return

  boxFilterGuidancePass(ws, r, s)

  # AV1 reconstruction weights:
  # r=2 uses cross=5, diag=6 -> sum = 4*5 + 4*6 + 5? Specifically:
  # Standard AV1 fast SGR (subsampled even/odd lines):
  # For unified full-grid pass, normalized weights sum to 32 (cross=4, diag=3, center=4 -> 4*4+4*3+4=32):
  # flt = ((A * x + B) + round) >> (SGRPROJ_SGR_BITS - SGRPROJ_RST_BITS)
  let shift = SGRPROJ_SGR_BITS + 5 - SGRPROJ_RST_BITS
  let roundVal = int32(1 shl (shift - 1))

  for y in 0 ..< UNIT_SIZE:
    let r0 = (y + PAD - 1) * UNIT_STRIDE + PAD
    let r1 = (y + PAD) * UNIT_STRIDE + PAD
    let r2 = (y + PAD + 1) * UNIT_STRIDE + PAD
    let srcRow = (uy + y + PAD) * STRIDE + (ux + PAD)
    let dstRow = y * UNIT_SIZE

    for x in 0 ..< UNIT_SIZE:
      let aSum =
        int32(ws.aMap[r0 + x - 1]) * 3 + int32(ws.aMap[r0 + x]) * 4 + int32(ws.aMap[r0 + x + 1]) * 3 +
        int32(ws.aMap[r1 + x - 1]) * 4 + int32(ws.aMap[r1 + x]) * 4 + int32(ws.aMap[r1 + x + 1]) * 4 +
        int32(ws.aMap[r2 + x - 1]) * 3 + int32(ws.aMap[r2 + x]) * 4 + int32(ws.aMap[r2 + x + 1]) * 3

      let bSum =
        int32(ws.bMap[r0 + x - 1]) * 3 + int32(ws.bMap[r0 + x]) * 4 + int32(ws.bMap[r0 + x + 1]) * 3 +
        int32(ws.bMap[r1 + x - 1]) * 4 + int32(ws.bMap[r1 + x]) * 4 + int32(ws.bMap[r1 + x + 1]) * 4 +
        int32(ws.bMap[r2 + x - 1]) * 3 + int32(ws.bMap[r2 + x]) * 4 + int32(ws.bMap[r2 + x + 1]) * 3

      let xPx = int32(ws.src[srcRow + x])
      let v = bSum * xPx + aSum
      fltOut[dstRow + x] = (v + roundVal) shr shift

proc restoreTileUnit*(
  ws: var SgrBuffers,
  ux, uy: int,
  paramIdx: int
) =
  let p = SGR_PARAM_TABLE[paramIdx]
  buildIntegralMaps(ws.src, ux, uy, ws.intSum, ws.intSq)
  reconstructUnit(ws, ux, uy, int(p.r0), p.s0, ws.flt0)
  reconstructUnit(ws, ux, uy, int(p.r1), p.s1, ws.flt1)

  let srcPtr = addr ws.src[(uy + PAD) * STRIDE + (ux + PAD)]
  let dstPtr = addr ws.dst[uy * FRAME_W + ux]
  sgr_blend_unit_relaxed(
    srcPtr, cint(STRIDE),
    addr ws.flt0[0], addr ws.flt1[0],
    dstPtr, cint(FRAME_W),
    cint(p.w0), cint(p.w1),
    cint(UNIT_SIZE)
  )
