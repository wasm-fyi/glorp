## MurmurHash3_x86_32 and FNV-1a 64-bit primitives (pure, allocation-free).

const
  FNV1A_OFFSET* = 14695981039346656037'u64
  FNV1A_PRIME*  = 1099511628211'u64

proc rotl32(x: uint32, r: uint32): uint32 {.inline.} =
  (x shl r) or (x shr (32'u32 - r))

proc fmix32(h0: uint32): uint32 {.inline.} =
  var h = h0
  h = h xor (h shr 16)
  h = h * 0x85ebca6b'u32
  h = h xor (h shr 13)
  h = h * 0xc2b2ae35'u32
  h = h xor (h shr 16)
  result = h

proc murmur3_32*(data: ptr uint8, len: int, seed: uint32): uint32 =
  const
    c1 = 0xcc9e2d51'u32
    c2 = 0x1b873593'u32
  var h1 = seed
  let nblocks = len div 4
  let bytes = cast[ptr UncheckedArray[uint8]](data)

  var i = 0
  while i < nblocks:
    let base = i * 4
    var k1 = uint32(bytes[base]) or
             (uint32(bytes[base + 1]) shl 8) or
             (uint32(bytes[base + 2]) shl 16) or
             (uint32(bytes[base + 3]) shl 24)
    k1 = k1 * c1
    k1 = rotl32(k1, 15)
    k1 = k1 * c2
    h1 = h1 xor k1
    h1 = rotl32(h1, 13)
    h1 = h1 * 5'u32 + 0xe6546b64'u32
    inc i

  let tail = nblocks * 4
  let rem = len and 3
  var k1 = 0'u32
  if rem >= 3:
    k1 = k1 xor (uint32(bytes[tail + 2]) shl 16)
  if rem >= 2:
    k1 = k1 xor (uint32(bytes[tail + 1]) shl 8)
  if rem >= 1:
    k1 = k1 xor uint32(bytes[tail])
    k1 = k1 * c1
    k1 = rotl32(k1, 15)
    k1 = k1 * c2
    h1 = h1 xor k1

  h1 = h1 xor uint32(len)
  result = fmix32(h1)

proc murmur3_32_parts*(a: ptr uint8, aLen: int, sep: uint8,
                       b: ptr uint8, bLen: int, seed: uint32): uint32 =
  ## Hash `a + sep + b` into a small stack buffer without heap allocation.
  var buf: array[128, uint8]
  var total = 0
  let pA = cast[ptr UncheckedArray[uint8]](a)
  let pB = cast[ptr UncheckedArray[uint8]](b)
  var i = 0
  while i < aLen and total < 127:
    buf[total] = pA[i]
    inc total
    inc i
  if total < 128:
    buf[total] = sep
    inc total
  i = 0
  while i < bLen and total < 128:
    buf[total] = pB[i]
    inc total
    inc i
  result = murmur3_32(addr buf[0], total, seed)

proc fnvMixU64*(h: uint64, v: uint64): uint64 {.inline.} =
  result = (h xor v) * FNV1A_PRIME

proc splitmix64*(state: var uint64): uint64 {.inline.} =
  state = state + 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  result = z xor (z shr 31)
