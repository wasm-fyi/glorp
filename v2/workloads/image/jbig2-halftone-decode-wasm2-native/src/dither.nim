{.push checks: off.}

import bitmap

const PAD = 2

var
  gRing2: array[2, array[MAX_BM_W + 4, int32]]
  gRing3: array[3, array[MAX_BM_W + 6, int32]]

proc divRoundPow2(val: int32, shift: int): int32 {.inline.} =
  if val >= 0:
    (val + (1'i32 shl (shift - 1))) shr shift
  else:
    -((-val + (1'i32 shl (shift - 1))) shr shift)

# Serpentine Floyd-Steinberg error-diffusion dithering with a 2-row rolling signed-error ring.
# Outputs 1-bit packed MSB-first bilevel bitmap (bit=1 for white >= 128, bit=0 for black).
proc ditherFloydSteinberg*(gray: ptr UncheckedArray[uint8], w, h: int, bm: var BilevelBitmap) =
  initBitmap(bm, w, h)
  let rowLen = w + 4
  for r in 0 ..< 2:
    for i in 0 ..< rowLen:
      gRing2[r][i] = 0

  for y in 0 ..< h:
    let cur = y and 1
    let nxt = cur xor 1
    for i in 0 ..< rowLen:
      gRing2[nxt][i] = 0

    let forward = (y and 1) == 0
    var x = if forward: 0 else: w - 1
    let dir = if forward: 1 else: -1

    for step in 0 ..< w:
      let val = int32(gray[y * w + x]) + gRing2[cur][x + PAD]
      let on = val >= 128
      setBit(bm, x, y, on)
      let quant = if on: 255'i32 else: 0'i32
      let err = val - quant

      # Exact error-conserving 7/16, 3/16, 5/16, 1/16 diffusion
      let e3 = (err * 3) div 16
      let e5 = (err * 5) div 16
      let e1 = err div 16
      let e7 = err - e3 - e5 - e1

      gRing2[cur][x + dir + PAD] += e7
      gRing2[nxt][x - dir + PAD] += e3
      gRing2[nxt][x + PAD] += e5
      gRing2[nxt][x + dir + PAD] += e1

      x += dir

# Serpentine Atkinson error-diffusion dithering (1/8 to 6 neighbors) with 3-row rolling ring.
proc ditherAtkinson*(gray: ptr UncheckedArray[uint8], w, h: int, bm: var BilevelBitmap) =
  initBitmap(bm, w, h)
  let rowLen = w + 6
  for r in 0 ..< 3:
    for i in 0 ..< rowLen:
      gRing3[r][i] = 0

  const APAD = 3
  for y in 0 ..< h:
    let r0 = y mod 3
    let r1 = (y + 1) mod 3
    let r2 = (y + 2) mod 3
    for i in 0 ..< rowLen:
      gRing3[r2][i] = 0

    let forward = (y and 1) == 0
    var x = if forward: 0 else: w - 1
    let dir = if forward: 1 else: -1

    for step in 0 ..< w:
      let val = int32(gray[y * w + x]) + gRing3[r0][x + APAD]
      let on = val >= 128
      setBit(bm, x, y, on)
      let quant = if on: 255'i32 else: 0'i32
      let err = val - quant
      let eighth = divRoundPow2(err, 3)

      gRing3[r0][x + dir + APAD] += eighth
      gRing3[r0][x + dir * 2 + APAD] += eighth
      gRing3[r1][x - dir + APAD] += eighth
      gRing3[r1][x + APAD] += eighth
      gRing3[r1][x + dir + APAD] += eighth
      gRing3[r2][x + APAD] += eighth

      x += dir
