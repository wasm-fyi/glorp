import types

proc glorpExp(x: float64): float64 {.importc: "exp", cdecl.}
proc glorpSin*(x: float64): float64 {.importc: "sin", cdecl.}
proc glorpCos*(x: float64): float64 {.importc: "cos", cdecl.}

proc csm_maxpool_2x2_simd*(src, dst: ptr uint8; src_dim: int32) {.importc, cdecl.}

proc drawWall(occ: var array[MapCells, uint8]; x0, y0, x1, y1: int32) =
  var ax = x0
  var ay = y0
  let dx = if x1 > x0: x1 - x0 else: x0 - x1
  let dy = if y1 > y0: y1 - y0 else: y0 - y1
  let sx: int32 = if x0 < x1: 1 else: -1
  let sy: int32 = if y0 < y1: 1 else: -1
  var err = dx - dy
  while true:
    if ax >= 0 and ax < MapDim and ay >= 0 and ay < MapDim:
      occ[ay * MapDim + ax] = 1'u8
    if ax == x1 and ay == y1:
      break
    let e2 = 2 * err
    if e2 > -dy:
      err -= dy
      ax += sx
    if e2 < dx:
      err += dx
      ay += sy

proc drawBox(occ: var array[MapCells, uint8]; cx, cy, rx, ry: int32) =
  drawWall(occ, cx - rx, cy - ry, cx + rx, cy - ry)
  drawWall(occ, cx + rx, cy - ry, cx + rx, cy + ry)
  drawWall(occ, cx + rx, cy + ry, cx - rx, cy + ry)
  drawWall(occ, cx - rx, cy + ry, cx - rx, cy - ry)

proc buildEnvironmentMap*(pyr: var GridPyramid) =
  for i in 0 ..< MapCells:
    pyr.occ[i] = 0'u8

  # Outer facility walls
  drawWall(pyr.occ, 14, 14, 240, 14)
  drawWall(pyr.occ, 240, 14, 240, 240)
  drawWall(pyr.occ, 240, 240, 14, 240)
  drawWall(pyr.occ, 14, 240, 14, 14)

  # Internal corridor partitions with doorways (asymmetric landmarks to break symmetry)
  drawWall(pyr.occ, 90, 14, 90, 95)
  drawWall(pyr.occ, 90, 130, 90, 200)
  drawWall(pyr.occ, 165, 45, 165, 145)
  drawWall(pyr.occ, 165, 180, 165, 240)
  drawWall(pyr.occ, 14, 145, 62, 145)
  drawWall(pyr.occ, 118, 95, 210, 95)
  drawWall(pyr.occ, 195, 175, 240, 195)

  # Angled diagonal bulkhead & storage crates/pillars
  drawWall(pyr.occ, 35, 60, 68, 36)
  drawBox(pyr.occ, 52, 195, 14, 10)
  drawBox(pyr.occ, 130, 155, 11, 15)
  drawBox(pyr.occ, 205, 55, 12, 12)
  drawBox(pyr.occ, 128, 48, 8, 8)
  drawBox(pyr.occ, 202, 138, 10, 14)

# 1D squared Euclidean Distance Transform (Felzenszwalb & Huttenlocher)
proc edt1d(f: ptr float32; d: ptr float32; v: ptr int32; z: ptr float32; n: int32) =
  let fArr = cast[ptr UncheckedArray[float32]](f)
  let dArr = cast[ptr UncheckedArray[float32]](d)
  let vArr = cast[ptr UncheckedArray[int32]](v)
  let zArr = cast[ptr UncheckedArray[float32]](z)

  var k: int32 = 0
  vArr[0] = 0
  zArr[0] = -1.0e20'f32
  zArr[1] = 1.0e20'f32

  for q in 1'i32 ..< n:
    var s: float32 = 0.0'f32
    while true:
      let vk = vArr[k]
      let fq = fArr[q]
      let fvk = fArr[vk]
      s = ((fq + float32(q * q)) - (fvk + float32(vk * vk))) / float32(2 * q - 2 * vk)
      if s > zArr[k]:
        break
      dec k
      if k < 0:
        k = 0
        break
    inc k
    vArr[k] = q
    zArr[k] = s
    zArr[k + 1] = 1.0e20'f32

  k = 0
  for q in 0'i32 ..< n:
    while zArr[k + 1] < float32(q):
      inc k
    let dx = float32(q - vArr[k])
    dArr[q] = dx * dx + fArr[vArr[k]]

proc buildLikelihoodPyramid*(pyr: var GridPyramid) =
  const infDist = 1.0e9'f32
  for i in 0 ..< MapCells:
    pyr.edtF[i] = if pyr.occ[i] != 0'u8: 0.0'f32 else: infDist

  var fBuf: array[MapDim, float32]
  var dBuf: array[MapDim, float32]
  var vBuf: array[MapDim, int32]
  var zBuf: array[MapDim + 1, float32]

  # Vertical pass
  for x in 0'i32 ..< MapDim:
    for y in 0'i32 ..< MapDim:
      fBuf[y] = pyr.edtF[y * MapDim + x]
    edt1d(addr fBuf[0], addr dBuf[0], addr vBuf[0], addr zBuf[0], MapDim)
    for y in 0'i32 ..< MapDim:
      pyr.tmpF[y * MapDim + x] = dBuf[y]

  # Horizontal pass
  for y in 0'i32 ..< MapDim:
    let row = y * MapDim
    edt1d(addr pyr.tmpF[row], addr pyr.edtF[row], addr vBuf[0], addr zBuf[0], MapDim)

  # Convert squared Euclidean cell distance into Gaussian likelihood quantized [1..255]
  const sigmaCells = 1.7'f64 # 1.7 * 0.05m = 0.085m
  const invTwoVar = 1.0'f64 / (2.0'f64 * sigmaCells * sigmaCells)

  for i in 0 ..< MapCells:
    let d2 = float64(pyr.edtF[i])
    let prob = glorpExp(-d2 * invTwoVar)
    var q = int32(prob * 254.0'f64 + 1.5'f64)
    if q < 1: q = 1
    if q > 255: q = 255
    pyr.l0[i] = uint8(q)

  # Build max-pooled multi-resolution pyramid L1..L4 via SIMD128
  csm_maxpool_2x2_simd(addr pyr.l0[0], addr pyr.l1[0], 256)
  csm_maxpool_2x2_simd(addr pyr.l1[0], addr pyr.l2[0], 128)
  csm_maxpool_2x2_simd(addr pyr.l2[0], addr pyr.l3[0], 64)
  csm_maxpool_2x2_simd(addr pyr.l3[0], addr pyr.l4[0], 32)

proc generateSyntheticScan*(
  pyr: GridPyramid;
  gtXCell, gtYCell, gtTheta: float32;
  scan: var Scan2D;
  seed: uint32
) =
  var rng = seed
  scan.count = 0
  for r in 0'i32 ..< MaxScanPts:
    let localAngle = -2.35619449'f32 + (float32(r) / float32(MaxScanPts - 1)) * 4.71238898'f32
    let worldAngle = float64(gtTheta + localAngle)
    let dirX = float32(glorpCos(worldAngle))
    let dirY = float32(glorpSin(worldAngle))

    var hitDistCells = -1.0'f32
    var t = 2.0'f32
    while t < 220.0'f32:
      let cx = int32(gtXCell + dirX * t + 0.5'f32)
      let cy = int32(gtYCell + dirY * t + 0.5'f32)
      if cx < 0 or cx >= MapDim or cy < 0 or cy >= MapDim:
        break
      if pyr.occ[cy * MapDim + cx] != 0'u8:
        hitDistCells = t
        break
      t += 0.45'f32

    if hitDistCells > 0.0'f32:
      # Add deterministic sub-cell measurement noise
      rng = rng xor (rng shl 13)
      rng = rng xor (rng shr 17)
      rng = rng xor (rng shl 5)
      let noiseCells = (float32(rng and 0xFF'u32) / 255.0'f32 - 0.5'f32) * 0.4'f32
      let rangeM = (hitDistCells + noiseCells) * MapRes
      let la = float64(localAngle)
      let idx = scan.count
      scan.lx[idx] = rangeM * float32(glorpCos(la))
      scan.ly[idx] = rangeM * float32(glorpSin(la))
      inc scan.count
