{.push checks: off.}

const
  MAX_BM_W* = 128
  MAX_BM_H* = 128
  MAX_STRIDE* = MAX_BM_W div 8

type
  BilevelBitmap* = object
    w*: int
    h*: int
    stride*: int
    bits*: array[MAX_BM_H * MAX_STRIDE, uint8]

proc initBitmap*(bm: var BilevelBitmap, w, h: int) =
  bm.w = w
  bm.h = h
  bm.stride = (w + 7) shr 3
  let total = bm.stride * h
  for i in 0 ..< total:
    bm.bits[i] = 0'u8

proc setBit*(bm: var BilevelBitmap, x, y: int, on: bool) {.inline.} =
  let idx = y * bm.stride + (x shr 3)
  let mask = uint8(0x80'u32 shr uint32(x and 7))
  if on:
    bm.bits[idx] = bm.bits[idx] or mask
  else:
    bm.bits[idx] = bm.bits[idx] and (not mask)

proc getBit*(bm: BilevelBitmap, x, y: int): int {.inline.} =
  let idx = y * bm.stride + (x shr 3)
  let shift = 7 - (x and 7)
  int((bm.bits[idx] shr uint8(shift)) and 1'u8)

proc countOnPixels*(bm: BilevelBitmap): int =
  var cnt = 0
  let total = bm.stride * bm.h
  for i in 0 ..< total:
    var b = bm.bits[i]
    while b != 0'u8:
      b = b and (b - 1'u8)
      inc cnt
  cnt

proc hashBitmap*(bm: BilevelBitmap, h: uint64): uint64 =
  var acc = h
  let total = bm.stride * bm.h
  for i in 0 ..< total:
    acc = (acc xor uint64(bm.bits[i])) * 1099511628211'u64
  acc
