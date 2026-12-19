# DirectX BC7 (BPTC) Full 8-Mode (Modes 0-7) Partition & PCA Encoder
# Uses Wasm 3.0 Relaxed-SIMD FMA & Tail-Call C kernels (`src/bc7_simd.c`).

import bc7_tables, bc7_pca, bc7_bitstream

# C Relaxed-SIMD & Tail-Call kernels imported from src/bc7_simd.c
proc bc7_block_ssd_fma*(orig64, dec64: ptr uint8): uint32 {.importc, cdecl.}
proc bc7_rotate_block_simd*(src64, dst64: ptr uint8, rot: int32) {.importc, cdecl.}
proc bc7_quantize_subset_simd*(
  block64: ptr uint8,
  part16: ptr uint8,
  subsetId: int32,
  palRgba: ptr uint8,
  hasAlpha: int32,
  idxBits: int32,
  outIdx16: ptr uint8
): uint32 {.importc, cdecl.}
proc bc7_quantize_scalar_simd*(
  block64: ptr uint8,
  palA: ptr uint8,
  numLevels: int32,
  outIdx16: ptr uint8
): uint32 {.importc, cdecl.}

type
  EncodeResult* = object
    blockBytes*: Bc7Block
    err*: uint32
    mode*: int32

# Build 4/8/16-entry RGBA palette from unquantized 8-bit endpoints
proc buildPalette(
  e0, e1: array[4, uint8],
  idxBits: int32,
  pal: var array[64, uint8]
) {.inline.} =
  let levels = 1'i32 shl idxBits
  for k in 0 ..< levels:
    let w = getWeight(idxBits, k)
    pal[k * 4 + 0] = interpChannel(e0[0], e1[0], w)
    pal[k * 4 + 1] = interpChannel(e0[1], e1[1], w)
    pal[k * 4 + 2] = interpChannel(e0[2], e1[2], w)
    pal[k * 4 + 3] = interpChannel(e0[3], e1[3], w)

# Enforce BC7 anchor MSB == 0 invariant by swapping endpoints & inverting indices if needed
proc fixAnchorSubset(
  epQ: var array[2, array[4, int32]],
  p0, p1: var int32,
  part: ptr array[16, uint8],
  subsetId, anchorPx, idxBits: int32,
  idx: var array[16, uint8]
) {.inline.} =
  let msb = 1'u8 shl (idxBits - 1)
  if (idx[anchorPx] and msb) != 0'u8:
    for c in 0 ..< 4:
      let t = epQ[0][c]
      epQ[0][c] = epQ[1][c]
      epQ[1][c] = t
    let tp = p0
    p0 = p1
    p1 = tp
    let maxIdx = uint8((1'i32 shl idxBits) - 1'i32)
    for i in 0 ..< 16:
      if int32(part[][i]) == subsetId:
        idx[i] = maxIdx - idx[i]

# Optimize a single subset with PCA -> LS refinement -> p-bit search -> Relaxed-SIMD quantizer
proc solveSubset(
  blk: ptr Block64,
  part: ptr array[16, uint8],
  subsetId: int32,
  cb, ab, epb, spb, idxBits: int32,
  outEpQ: var array[2, array[4, int32]],
  outP0, outP1: var int32,
  outIdx: var array[16, uint8]
): uint32 =
  let useAlpha = (ab > 0)
  var f0, f1: RgbaF
  pcaEndpoints(blk, part, subsetId, useAlpha, f0, f1)

  # 1 pass of unquantized projection + closed-form least-squares refinement
  var initPal: array[64, uint8]
  var u0, u1: array[4, uint8]
  for c in 0 ..< 4:
    u0[c] = uint8(int32(f0[c] + 0.5'f32))
    u1[c] = uint8(int32(f1[c] + 0.5'f32))
  if not useAlpha:
    u0[3] = 255'u8
    u1[3] = 255'u8
  buildPalette(u0, u1, idxBits, initPal)
  var tmpIdx: array[16, uint8]
  discard bc7_quantize_subset_simd(
    addr blk[][0], addr part[][0], subsetId, addr initPal[0],
    if useAlpha: 1'i32 else: 0'i32, idxBits, addr tmpIdx[0]
  )
  refineEndpointsLS(blk, part, subsetId, addr tmpIdx, idxBits, useAlpha, f0, f1)

  let numPCombos =
    if epb > 0: 4'i32
    elif spb > 0: 2'i32
    else: 1'i32

  var bestErr = high(uint32)
  let hasP = (epb > 0) or (spb > 0)
  let cPrec = cb + (if hasP: 1 else: 0)
  let aPrec = ab + (if hasP: 1 else: 0)

  for pc in 0 ..< numPCombos:
    let pb0 =
      if epb > 0: pc and 1
      elif spb > 0: pc and 1
      else: -1'i32
    let pb1 =
      if epb > 0: (pc shr 1) and 1
      elif spb > 0: pc and 1
      else: -1'i32

    var qEp: array[2, array[4, int32]]
    var e8_0, e8_1: array[4, uint8]
    for c in 0 ..< 3:
      qEp[0][c] = quantizeEndpointChannel(f0[c], cb, pb0)
      qEp[1][c] = quantizeEndpointChannel(f1[c], cb, pb1)
      let raw0 = if hasP: (qEp[0][c] shl 1) or pb0 else: qEp[0][c]
      let raw1 = if hasP: (qEp[1][c] shl 1) or pb1 else: qEp[1][c]
      e8_0[c] = unquantizeChannel(raw0, cPrec)
      e8_1[c] = unquantizeChannel(raw1, cPrec)
    if useAlpha:
      qEp[0][3] = quantizeEndpointChannel(f0[3], ab, pb0)
      qEp[1][3] = quantizeEndpointChannel(f1[3], ab, pb1)
      let rawA0 = if hasP: (qEp[0][3] shl 1) or pb0 else: qEp[0][3]
      let rawA1 = if hasP: (qEp[1][3] shl 1) or pb1 else: qEp[1][3]
      e8_0[3] = unquantizeChannel(rawA0, aPrec)
      e8_1[3] = unquantizeChannel(rawA1, aPrec)
    else:
      qEp[0][3] = 0
      qEp[1][3] = 0
      e8_0[3] = 255'u8
      e8_1[3] = 255'u8

    var pal: array[64, uint8]
    buildPalette(e8_0, e8_1, idxBits, pal)
    var candIdx: array[16, uint8]
    let err = bc7_quantize_subset_simd(
      addr blk[][0], addr part[][0], subsetId, addr pal[0],
      if useAlpha: 1'i32 else: 0'i32, idxBits, addr candIdx[0]
    )
    if err < bestErr:
      bestErr = err
      outEpQ = qEp
      outP0 = if hasP: pb0 else: 0'i32
      outP1 = if hasP: pb1 else: 0'i32
      for i in 0 ..< 16:
        if int32(part[][i]) == subsetId:
          outIdx[i] = candIdx[i]

  return bestErr

# Select top-K partitions by minimum subset variance across 0 ..< numParts
proc selectTopPartitions(
  blk: ptr Block64,
  ns, numParts, topK: int32,
  useAlpha: bool,
  outParts: var array[8, int32]
) =
  var bestScore: array[8, float32]
  for k in 0 ..< topK:
    bestScore[k] = 1e30'f32
    outParts[k] = k

  for p in 0 ..< numParts:
    let partPtr = if ns == 2: unsafeAddr P2[p] else: unsafeAddr P3[p]
    let sc = partitionVariance(blk, partPtr, ns, useAlpha)
    if sc < bestScore[topK - 1]:
      var pos = topK - 1
      while pos > 0 and sc < bestScore[pos - 1]:
        bestScore[pos] = bestScore[pos - 1]
        outParts[pos] = outParts[pos - 1]
        pos -= 1
      bestScore[pos] = sc
      outParts[pos] = p

# Evaluate single-index modes: 0, 1, 2, 3, 6, 7
proc tryStandardMode(
  blk: ptr Block64,
  mode: int32,
  best: var EncodeResult
) =
  let d = MODE_DESC[mode]
  let useAlpha = (d.ab > 0)

  var candParts: array[8, int32]
  var numCand = 1'i32
  if d.ns == 1:
    candParts[0] = 0
  else:
    let totalParts = 1'i32 shl d.pb # 16 for Mode 0, 64 for Modes 1/2/3/7
    numCand = if mode == 0: 4'i32 else: 6'i32
    selectTopPartitions(blk, d.ns, totalParts, numCand, useAlpha, candParts)

  for ci in 0 ..< numCand:
    let pIdx = candParts[ci]
    let partPtr =
      if d.ns == 1: unsafeAddr PART1
      elif d.ns == 2: unsafeAddr P2[pIdx]
      else: unsafeAddr P3[pIdx]

    var params: Bc7EncodedParams
    params.mode = mode
    params.part = pIdx
    var totalErr = 0'u32

    for s in 0 ..< d.ns:
      var p0 = 0'i32
      var p1 = 0'i32
      let subErr = solveSubset(
        blk, partPtr, s, d.cb, d.ab, d.epb, d.spb, d.ib,
        params.epQ[s], p0, p1, params.idx
      )
      totalErr += subErr
      if totalErr >= best.err:
        break
      let anc = subsetAnchor(d.ns, pIdx, s)
      fixAnchorSubset(params.epQ[s], p0, p1, partPtr, s, anc, d.ib, params.idx)
      if d.epb > 0:
        params.pbits[s * 2] = p0
        params.pbits[s * 2 + 1] = p1
      elif d.spb > 0:
        params.pbits[s] = p0

    if totalErr < best.err:
      best.err = totalErr
      best.mode = mode
      best.blockBytes = packBc7Block(params)

# Evaluate dual-index + channel-rotation modes: Mode 4 (5+6, 2b/3b, idxSel) & Mode 5 (7+8, 2b/2b)
proc tryDualIndexMode(
  blk: ptr Block64,
  mode: int32,
  best: var EncodeResult
) =
  let d = MODE_DESC[mode]
  let partPtr = unsafeAddr PART1
  let numSel = if mode == 4: 2'i32 else: 1'i32

  for rot in 0'i32 ..< 4'i32:
    var rotBlk: Block64
    bc7_rotate_block_simd(addr blk[][0], addr rotBlk[0], rot)

    # Estimate RGB endpoints via PCA & alpha endpoints via min/max on rotated block
    var f0, f1: RgbaF
    pcaEndpoints(addr rotBlk, partPtr, 0, false, f0, f1)
    var minA = 255'i32
    var maxA = 0'i32
    for i in 0 ..< 16:
      let a = int32(rotBlk[i * 4 + 3])
      if a < minA: minA = a
      if a > maxA: maxA = a

    for sel in 0'i32 ..< numSel:
      let cBits = if mode == 4 and sel == 1: d.ib2 else: d.ib
      let aBits = if mode == 4 and sel == 1: d.ib else: d.ib2

      # Quantize RGB endpoints (no p-bits in Modes 4 & 5)
      var cEp0, cEp1: array[3, int32]
      var c8_0, c8_1: array[4, uint8]
      for c in 0 ..< 3:
        cEp0[c] = quantizeEndpointChannel(f0[c], d.cb, -1)
        cEp1[c] = quantizeEndpointChannel(f1[c], d.cb, -1)
        c8_0[c] = unquantizeChannel(cEp0[c], d.cb)
        c8_1[c] = unquantizeChannel(cEp1[c], d.cb)
      c8_0[3] = 255'u8
      c8_1[3] = 255'u8

      var cPal: array[64, uint8]
      buildPalette(c8_0, c8_1, cBits, cPal)
      var cIdx: array[16, uint8]
      # Note: pass opaque dummy block with alpha=255 so RGB quantizer has 0 alpha penalty
      var rgbOnlyBlk = rotBlk
      for i in 0 ..< 16: rgbOnlyBlk[i * 4 + 3] = 255'u8
      let cErr = bc7_quantize_subset_simd(
        addr rgbOnlyBlk[0], unsafeAddr PART1[0], 0, addr cPal[0], 0, cBits, addr cIdx[0]
      )
      if cErr >= best.err:
        continue

      # Quantize scalar alpha channel
      var aEp0 = quantizeEndpointChannel(float32(minA), d.ab, -1)
      var aEp1 = quantizeEndpointChannel(float32(maxA), d.ab, -1)
      let a8_0 = unquantizeChannel(aEp0, d.ab)
      let a8_1 = unquantizeChannel(aEp1, d.ab)
      let aLevels = 1'i32 shl aBits
      var aPal: array[8, uint8]
      for k in 0 ..< aLevels:
        aPal[k] = interpChannel(a8_0, a8_1, getWeight(aBits, k))
      var aIdx: array[16, uint8]
      let aErr = bc7_quantize_scalar_simd(addr rotBlk[0], addr aPal[0], aLevels, addr aIdx[0])

      let totalErr = cErr + aErr
      if totalErr < best.err:
        # Enforce pixel-0 anchor MSB == 0 independently for color & alpha streams!
        let cMsb = 1'u8 shl (cBits - 1)
        if (cIdx[0] and cMsb) != 0'u8:
          for c in 0 ..< 3:
            let t = cEp0[c]; cEp0[c] = cEp1[c]; cEp1[c] = t
          let maxC = uint8((1'i32 shl cBits) - 1'i32)
          for i in 0 ..< 16: cIdx[i] = maxC - cIdx[i]

        let aMsb = 1'u8 shl (aBits - 1)
        if (aIdx[0] and aMsb) != 0'u8:
          let t = aEp0; aEp0 = aEp1; aEp1 = t
          let maxAIdx = uint8((1'i32 shl aBits) - 1'i32)
          for i in 0 ..< 16: aIdx[i] = maxAIdx - aIdx[i]

        var params: Bc7EncodedParams
        params.mode = mode
        params.rot = rot
        params.idxSel = sel
        for c in 0 ..< 3:
          params.epQ[0][0][c] = cEp0[c]
          params.epQ[0][1][c] = cEp1[c]
        params.epQ[0][0][3] = aEp0
        params.epQ[0][1][3] = aEp1
        if mode == 4 and sel == 1:
          params.idx = aIdx   # 2-bit stream holds alpha
          params.idx2 = cIdx  # 3-bit stream holds color
        else:
          params.idx = cIdx
          params.idx2 = aIdx

        best.err = totalErr
        best.mode = mode
        best.blockBytes = packBc7Block(params)

# Encode a single 4x4 RGBA8 block by searching ALL 8 DirectX BC7 modes (0..7)
proc encodeBc7Block*(blk: var Block64): EncodeResult =
  result.err = high(uint32)
  result.mode = 6

  var hasTransparency = false
  for i in 0 ..< 16:
    if blk[i * 4 + 3] < 255'u8:
      hasTransparency = true
      break

  # Always search Mode 6 (high-precision 1-subset RGBA) and Mode 7 (2-subset RGBA)
  tryStandardMode(addr blk, 6, result)
  tryStandardMode(addr blk, 7, result)

  # Search Mode 4 & Mode 5 (dual-index + 4-way Relaxed-SIMD channel rotation)
  tryDualIndexMode(addr blk, 4, result)
  tryDualIndexMode(addr blk, 5, result)

  # Search opaque partition Modes 0, 1, 2, 3 when alpha is opaque or near-opaque
  if not hasTransparency:
    tryStandardMode(addr blk, 1, result)
    tryStandardMode(addr blk, 3, result)
    tryStandardMode(addr blk, 0, result)
    tryStandardMode(addr blk, 2, result)
