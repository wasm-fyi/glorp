import satd

proc glorp_heap_reset() {.importc.}

var
  gCurr: array[FramePixels, uint8]
  gRef: array[FramePixels, uint8]

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var acc = h
  var s = 0
  while s < 64:
    acc = (acc xor ((v shr s) and 0xFF'u64)) * 1099511628211'u64
    s += 8
  acc

proc verifyKat(): bool =
  var a: array[16, uint8]
  var b: array[16, uint8]

  # 1. Zero residual -> SATD == 0
  for i in 0 ..< 16:
    a[i] = uint8(40 + i * 7)
    b[i] = a[i]
  if satd4x4(a, 0, 4, b, 0, 4) != 0'u32:
    return false

  # 2. Constant residual c = 10 -> DC transform coeff = 160, all others 0 -> SATD = 80
  for i in 0 ..< 16:
    a[i] = 110'u8
    b[i] = 100'u8
  if satd4x4(a, 0, 4, b, 0, 4) != 80'u32:
    return false

  # 3. Orthogonal alternating checkerboard residual (+8 / -8) -> single AC coeff = 128 -> SATD = 64
  for r in 0 ..< 4:
    for c in 0 ..< 4:
      let sign = if ((r xor c) and 1) == 0: 8 else: -8
      a[(r shl 2) + c] = uint8(100 + sign)
      b[(r shl 2) + c] = 100'u8
  if satd4x4(a, 0, 4, b, 0, 4) != 64'u32:
    return false

  # 4. Intra_4x4 Vertical mode decision selects imVertical with SATD 0
  var top: array[8, uint8] = [30'u8, 80, 140, 210, 210, 210, 210, 210]
  var left: array[4, uint8] = [30'u8, 30, 30, 30]
  for r in 0 ..< 4:
    for c in 0 ..< 4:
      a[(r shl 2) + c] = top[c]
  let dec = decideIntra4x4(a, 0, 4, top, left, 30'u8)
  if dec.bestMode != imVertical or dec.bestSatd != 0'u32:
    return false

  true

proc synthesizeFrame(buf: var array[FramePixels, uint8], frameIdx: int) =
  for y in 0 ..< FrameH:
    for x in 0 ..< FrameW:
      let sx = x + frameIdx * 2
      let sy = y + frameIdx
      let edge = if (((sx div 16) + (sy div 16)) and 1) == 0: 185 else: 45
      let tex = ((sx * 5 + sy * 3) and 31) - 16
      let diag = if abs(x - y - frameIdx * 4) < 6: 35 else: 0
      var v = edge + tex + diag
      if v < 8: v = 8
      if v > 248: v = 248
      buf[y * FrameW + x] = uint8(v)

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  if not verifyKat():
    return 0xDEAD0001'u64

  var h = 14695981039346656037'u64
  synthesizeFrame(gRef, 0)

  for frame in 1 .. 4:
    synthesizeFrame(gCurr, frame)

    # 1. Intra_4x4 SATD mode decision across all interior 4x4 blocks
    var totalIntraSatd: uint64 = 0
    var modeCounts: array[5, uint32]
    var by = 4
    while by < FrameH - 4:
      var bx = 4
      while bx < FrameW - 8:
        var top: array[8, uint8]
        var left: array[4, uint8]
        for i in 0 ..< 8:
          top[i] = gCurr[(by - 1) * FrameW + (bx + i)]
        for i in 0 ..< 4:
          left[i] = gCurr[(by + i) * FrameW + (bx - 1)]
        let topLeft = gCurr[(by - 1) * FrameW + (bx - 1)]

        let dec = decideIntra4x4(gCurr, by * FrameW + bx, FrameW, top, left, topLeft)
        totalIntraSatd += uint64(dec.bestSatd)
        modeCounts[ord(dec.bestMode)] += 1'u32
        h = fnv1a64(h, uint64(ord(dec.bestMode)))
        h = fnv1a64(h, uint64(dec.bestSatd))
        bx += 4
      by += 4

    # 2. Inter 16x16 macroblock SATD comparison across candidate MVs
    let candMvs = [(0, 0), (-2, -1), (-4, -2), (2, 1)]
    var totalInterSatd: uint64 = 0
    var my = 16
    while my < FrameH - 16:
      var mx = 16
      while mx < FrameW - 16:
        var bestMbSatd = high(uint32)
        var bestMvIdx = 0
        for mIdx in 0 ..< candMvs.len:
          let rx = mx + candMvs[mIdx][0]
          let ry = my + candMvs[mIdx][1]
          let s = satd16x16(gCurr, my * FrameW + mx, FrameW, gRef, ry * FrameW + rx, FrameW)
          if s < bestMbSatd:
            bestMbSatd = s
            bestMvIdx = mIdx
        totalInterSatd += uint64(bestMbSatd)
        h = fnv1a64(h, uint64(bestMbSatd))
        h = fnv1a64(h, uint64(bestMvIdx))
        mx += 16
      my += 16

    h = fnv1a64(h, totalIntraSatd)
    h = fnv1a64(h, totalInterSatd)
    for m in 0 ..< 5:
      h = fnv1a64(h, uint64(modeCounts[m]))

    gRef = gCurr

  h
