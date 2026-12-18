const
  IMG_W* = 96
  IMG_H* = 96
  IMG_N* = IMG_W * IMG_H

type
  EdgeMaps* = object
    prewittGx*: seq[int16]
    prewittGy*: seq[int16]
    scharrGx*: seq[int16]
    scharrGy*: seq[int16]
    scharrMag*: seq[uint16]
    gaussBlur*: seq[uint8]
    logResp*: seq[int16]
    zeroCross*: seq[uint8] # 0 = none, 1..16 = sub-pixel quantized edge strength

proc clampCoord(v, limit: int): int {.inline.} =
  if v < 0: 0
  elif v >= limit: limit - 1
  else: v

proc isqrt32(n: uint32): uint16 {.inline.} =
  var x = n
  var res = 0'u32
  var bit = 1'u32 shl 30
  while bit > x:
    bit = bit shr 2
  while bit != 0'u32:
    if x >= res + bit:
      x -= res + bit
      res = (res shr 1) + bit
    else:
      res = res shr 1
    bit = bit shr 2
  uint16(min(res, 65535'u32))

proc computePrewittAndScharr*(img: seq[uint8]; maps: var EdgeMaps) =
  maps.prewittGx.setLen(IMG_N)
  maps.prewittGy.setLen(IMG_N)
  maps.scharrGx.setLen(IMG_N)
  maps.scharrGy.setLen(IMG_N)
  maps.scharrMag.setLen(IMG_N)

  for y in 0 ..< IMG_H:
    let ym1 = clampCoord(y - 1, IMG_H)
    let yp1 = clampCoord(y + 1, IMG_H)
    for x in 0 ..< IMG_W:
      let xm1 = clampCoord(x - 1, IMG_W)
      let xp1 = clampCoord(x + 1, IMG_W)

      let p00 = int32(img[ym1 * IMG_W + xm1])
      let p01 = int32(img[ym1 * IMG_W + x])
      let p02 = int32(img[ym1 * IMG_W + xp1])
      let p10 = int32(img[y * IMG_W + xm1])
      let p12 = int32(img[y * IMG_W + xp1])
      let p20 = int32(img[yp1 * IMG_W + xm1])
      let p21 = int32(img[yp1 * IMG_W + x])
      let p22 = int32(img[yp1 * IMG_W + xp1])

      # Prewitt 3x3: [-1 0 1; -1 0 1; -1 0 1] and transpose
      let pgx = (p02 + p12 + p22) - (p00 + p10 + p20)
      let pgy = (p20 + p21 + p22) - (p00 + p01 + p02)

      # Scharr 3x3 rotationally symmetric kernel: [-3 0 3; -10 0 10; -3 0 3]
      let sgx = 3 * (p02 - p00) + 10 * (p12 - p10) + 3 * (p22 - p20)
      let sgy = 3 * (p20 - p00) + 10 * (p21 - p01) + 3 * (p22 - p02)

      let idx = y * IMG_W + x
      maps.prewittGx[idx] = int16(pgx)
      maps.prewittGy[idx] = int16(pgy)
      maps.scharrGx[idx] = int16(sgx)
      maps.scharrGy[idx] = int16(sgy)

      let mag2 = uint32(sgx * sgx + sgy * sgy)
      maps.scharrMag[idx] = isqrt32(mag2)

const LOG_5X5: array[25, int32] = [
   0,  0, -1,  0,  0,
   0, -1, -2, -1,  0,
  -1, -2, 16, -2, -1,
   0, -1, -2, -1,  0,
   0,  0, -1,  0,  0
]

proc computeGaussianAndLoG*(img: seq[uint8]; maps: var EdgeMaps) =
  maps.gaussBlur.setLen(IMG_N)
  maps.logResp.setLen(IMG_N)
  maps.zeroCross.setLen(IMG_N)

  # Separable 5-tap Gaussian [1, 4, 6, 4, 1] / 16
  var tmp = newSeq[uint16](IMG_N)
  for y in 0 ..< IMG_H:
    for x in 0 ..< IMG_W:
      let s =
        uint32(img[y * IMG_W + clampCoord(x - 2, IMG_W)]) +
        4'u32 * uint32(img[y * IMG_W + clampCoord(x - 1, IMG_W)]) +
        6'u32 * uint32(img[y * IMG_W + x]) +
        4'u32 * uint32(img[y * IMG_W + clampCoord(x + 1, IMG_W)]) +
        uint32(img[y * IMG_W + clampCoord(x + 2, IMG_W)])
      tmp[y * IMG_W + x] = uint16(s)

  for y in 0 ..< IMG_H:
    for x in 0 ..< IMG_W:
      let s =
        uint32(tmp[clampCoord(y - 2, IMG_H) * IMG_W + x]) +
        4'u32 * uint32(tmp[clampCoord(y - 1, IMG_H) * IMG_W + x]) +
        6'u32 * uint32(tmp[y * IMG_W + x]) +
        4'u32 * uint32(tmp[clampCoord(y + 1, IMG_H) * IMG_W + x]) +
        uint32(tmp[clampCoord(y + 2, IMG_H) * IMG_W + x])
      maps.gaussBlur[y * IMG_W + x] = uint8((s + 128'u32) shr 8)

  # 5x5 discrete Laplacian-of-Gaussian (LoG)
  for y in 0 ..< IMG_H:
    for x in 0 ..< IMG_W:
      var acc = 0'i32
      for ky in -2 .. 2:
        let yy = clampCoord(y + ky, IMG_H)
        for kx in -2 .. 2:
          let xx = clampCoord(x + kx, IMG_W)
          let w = LOG_5X5[(ky + 2) * 5 + (kx + 2)]
          if w != 0:
            acc += w * int32(maps.gaussBlur[yy * IMG_W + xx])
      maps.logResp[y * IMG_W + x] = int16(clamp(acc, -32768, 32767))

  # Sub-pixel zero-crossing edge detector across 4 opposing directions
  const THRESHOLD = 48'i32
  for y in 1 ..< IMG_H - 1:
    for x in 1 ..< IMG_W - 1:
      let idx = y * IMG_W + x
      let c = int32(maps.logResp[idx])
      let pairs = [
        (int32(maps.logResp[idx - 1]), int32(maps.logResp[idx + 1])),
        (int32(maps.logResp[idx - IMG_W]), int32(maps.logResp[idx + IMG_W])),
        (int32(maps.logResp[idx - IMG_W - 1]), int32(maps.logResp[idx + IMG_W + 1])),
        (int32(maps.logResp[idx - IMG_W + 1]), int32(maps.logResp[idx + IMG_W - 1]))
      ]
      var bestDiff = 0'i32
      var subPixelQ = 0'u8
      for p in pairs:
        let a = p[0]
        let b = p[1]
        if (a > 0 and b < 0) or (a < 0 and b > 0):
          let diff = abs(a - b)
          if diff > THRESHOLD and diff > bestDiff:
            bestDiff = diff
            # Sub-pixel crossing offset quantized to 1..16 using |c| / |a - b|
            let num = abs(c) * 15
            subPixelQ = uint8(1 + min(15, num div diff))
      maps.zeroCross[idx] = subPixelQ
