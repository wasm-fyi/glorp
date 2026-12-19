## 8x8 HEVC-style integer DCT-II and IDCT-II plus scan tables.

const
  # Diagonal up-right scan order for 8x8 transform unit (64 coefficients)
  DiagScan8x8*: array[64, int32] = [
     0'i32,  8,  1, 16,  9,  2, 24, 17,
    10,  3, 32, 25, 18, 11,  4, 40,
    33, 26, 19, 12,  5, 48, 41, 34,
    27, 20, 13,  6, 56, 49, 42, 35,
    28, 21, 14,  7, 57, 50, 43, 36,
    29, 22, 15, 58, 51, 44, 37, 30,
    23, 59, 52, 45, 38, 31, 60, 53,
    46, 39, 61, 54, 47, 62, 55, 63
  ]

  # Horizontal-first scan order for vertical-dominant intra modes
  HorizScan8x8*: array[64, int32] = [
     0'i32,  1,  2,  3,  4,  5,  6,  7,
     8,  9, 10, 11, 12, 13, 14, 15,
    16, 17, 18, 19, 20, 21, 22, 23,
    24, 25, 26, 27, 28, 29, 30, 31,
    32, 33, 34, 35, 36, 37, 38, 39,
    40, 41, 42, 43, 44, 45, 46, 47,
    48, 49, 50, 51, 52, 53, 54, 55,
    56, 57, 58, 59, 60, 61, 62, 63
  ]

  # HEVC 8-point integer DCT basis rows (scaled by ~64)
  Dct8x8Matrix: array[8, array[8, int32]] = [
    [64'i32, 64, 64, 64, 64, 64, 64, 64],
    [89'i32, 75, 50, 18, -18, -50, -75, -89],
    [83'i32, 36, -36, -83, -83, -36, 36, 83],
    [75'i32, -18, -89, -50, 50, 89, 18, -75],
    [64'i32, -64, -64, 64, 64, -64, -64, 64],
    [50'i32, -89, 18, 75, -75, -18, 89, -50],
    [36'i32, -83, 83, -36, -36, 83, -83, 36],
    [18'i32, -50, 75, -89, 89, -75, 50, -18]
  ]

proc forwardDct8x8*(src: ptr UncheckedArray[int16]; dst: ptr UncheckedArray[int32]) =
  var tmp: array[64, int32]
  # Pass 1: horizontal 1D DCT
  for y in 0 ..< 8:
    let rowBase = y * 8
    for u in 0 ..< 8:
      var acc = 0'i32
      for x in 0 ..< 8:
        acc += int32(src[rowBase + x]) * Dct8x8Matrix[u][x]
      tmp[rowBase + u] = (acc + 2) shr 2

  # Pass 2: vertical 1D DCT
  for x in 0 ..< 8:
    for v in 0 ..< 8:
      var acc = 0'i32
      for y in 0 ..< 8:
        acc += tmp[y * 8 + x] * Dct8x8Matrix[v][y]
      dst[v * 8 + x] = (acc + 256) shr 9

proc inverseDct8x8*(src: ptr UncheckedArray[int32]; dst: ptr UncheckedArray[int16]) =
  var tmp: array[64, int32]
  # Pass 1: vertical 1D IDCT
  for x in 0 ..< 8:
    for y in 0 ..< 8:
      var acc = 0'i32
      for v in 0 ..< 8:
        acc += src[v * 8 + x] * Dct8x8Matrix[v][y]
      tmp[y * 8 + x] = (acc + 64) shr 7

  # Pass 2: horizontal 1D IDCT
  for y in 0 ..< 8:
    let rowBase = y * 8
    for x in 0 ..< 8:
      var acc = 0'i32
      for u in 0 ..< 8:
        acc += tmp[rowBase + u] * Dct8x8Matrix[u][x]
      var val = (acc + 1024) shr 11
      if val < -255: val = -255
      elif val > 255: val = 255
      dst[rowBase + x] = int16(val)
