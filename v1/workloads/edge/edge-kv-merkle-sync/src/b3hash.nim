{.push checks: off.}

type
  Blake3Hasher* {.importc: "blake3_hasher", header: "blake3.h", bycopy.} = object
  Hash128* = array[16, uint8]
  Hash256* = array[32, uint8]

proc blake3Init*(self: ptr Blake3Hasher) {.importc: "blake3_hasher_init", header: "blake3.h".}
proc blake3Update*(self: ptr Blake3Hasher; input: pointer; inputLen: csize_t) {.importc: "blake3_hasher_update", header: "blake3.h".}
proc blake3Finalize*(self: ptr Blake3Hasher; outPtr: pointer; outLen: csize_t) {.importc: "blake3_hasher_finalize", header: "blake3.h".}

proc b3Hash128*(data: ptr uint8; len: int; outH: var Hash128) =
  var h: Blake3Hasher
  blake3Init(addr h)
  if len > 0:
    blake3Update(addr h, data, csize_t(len))
  blake3Finalize(addr h, addr outH[0], csize_t(16))

proc b3Hash256*(data: ptr uint8; len: int; outH: var Hash256) =
  var h: Blake3Hasher
  blake3Init(addr h)
  if len > 0:
    blake3Update(addr h, data, csize_t(len))
  blake3Finalize(addr h, addr outH[0], csize_t(32))

proc hashEq*(a, b: Hash128): bool {.inline.} =
  for i in 0 ..< 16:
    if a[i] != b[i]: return false
  true

proc zeroHash*(h: var Hash128) {.inline.} =
  for i in 0 ..< 16:
    h[i] = 0'u8

proc verifyBlake3Vector*(): bool =
  # Official BLAKE3 test vector for empty input ""
  const expected: array[32, uint8] = [
    0xaf'u8, 0x13, 0x49, 0xb9, 0xf5, 0xf9, 0xa1, 0xa6,
    0xa0, 0x40, 0x4d, 0xea, 0x36, 0xdc, 0xc9, 0x49,
    0x9b, 0xcb, 0x25, 0xc9, 0xad, 0xc1, 0x12, 0xb7,
    0xcc, 0x9a, 0x93, 0xca, 0xe4, 0x1f, 0x32, 0x62
  ]
  var outH: Hash256
  b3Hash256(nil, 0, outH)
  for i in 0 ..< 32:
    if outH[i] != expected[i]:
      return false
  true
