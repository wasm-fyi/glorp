{.push checks: off.}

import siphash

proc mix64(hIn, x: uint64): uint64 {.inline.} =
  var h = hIn xor x
  h *= 0x100000001b3'u64
  h = h xor (h shr 33)
  h *= 0xff51afd7ed558ccd'u64
  h xor (h shr 33)

proc verifyVectors(): bool =
  var key: array[16, uint8]
  for i in 0 ..< 16:
    key[i] = uint8(i)
  let k0 = loadLe64(key, 0)
  let k1 = loadLe64(key, 8)

  var msg15: array[15, uint8]
  for i in 0 ..< 15:
    msg15[i] = uint8(i)

  var emptyMsg: array[0, uint8]

  # Official Aumasson-Bernstein SipHash-2-4 64-bit vectors (len=0 and len=15)
  if sipHash24_64(k0, k1, emptyMsg) != 0x726fdb47dd0e0e31'u64:
    return false
  if sipHash24_64(k0, k1, msg15) != 0xa129ca6149be45e5'u64:
    return false

  # SipHash-2-4 128-bit vectors (len=0 and len=15)
  var lo, hi: uint64
  sipHash24_128(k0, k1, emptyMsg, lo, hi)
  if lo != 0xe6a825ba047f81a3'u64 or hi != 0x930255c71472f66d'u64:
    return false

  sipHash24_128(k0, k1, msg15, lo, hi)
  if lo != 0x11a8b03399e99354'u64 or hi != 0xd9c3cf970fec087e'u64:
    return false

  # SipHash-1-3 64-bit and 128-bit vectors (len=15)
  if sipHash13_64(k0, k1, msg15) != 0xd320d86d2a519956'u64:
    return false

  sipHash13_128(k0, k1, msg15, lo, hi)
  if lo != 0x6c52bdb205557ec1'u64 or hi != 0x09017e1eeccd2129'u64:
    return false

  true

proc benchmark*(): uint64 {.exportc.} =
  if not verifyVectors():
    return 0xdead000100000001'u64

  var digest = 0xcbf29ce484222325'u64
  var buf: array[256, uint8]
  var buckets: array[64, uint16]

  # Phase 1: Keyed SipHash-2-4 (64-bit & 128-bit) and SipHash-1-3 across short packet sizes 0..64 and 256B
  for round in 0 ..< 16:
    let k0 = 0x243f6a8885a308d3'u64 xor (uint64(round) * 0x9e3779b97f4a7c15'u64)
    let k1 = 0x13198a2e03707344'u64 xor (uint64(round) * 0xbf58476d1ce4e5b9'u64)
    for i in 0 ..< 256:
      buf[i] = uint8((i * 37 + round * 13 + 7) and 0xff)

    for length in 0 .. 64:
      let t24 = sipHash24_64(k0, k1, buf.toOpenArray(0, length - 1))
      let t13 = sipHash13_64(k0, k1, buf.toOpenArray(0, length - 1))
      var lo, hi: uint64
      sipHash24_128(k0, k1, buf.toOpenArray(0, length - 1), lo, hi)
      digest = mix64(digest, t24 xor t13)
      digest = mix64(digest, lo)
      digest = mix64(digest, hi)

    var loFull, hiFull: uint64
    sipHash24_128(k0, k1, buf, loFull, hiFull)
    digest = mix64(digest, sipHash24_64(k0, k1, buf) xor loFull xor hiFull)

  # Phase 2: Hash-table flood-protection bucket dispersion across 512 short keys
  for i in 0 ..< 64:
    buckets[i] = 0'u16
  let htK0 = 0xa4093822299f31d0'u64
  let htK1 = 0x082efa98ec4e6c89'u64
  var shortKey: array[12, uint8]
  for item in 0 ..< 512:
    for j in 0 ..< 12:
      shortKey[j] = uint8(((item * 19 + j * 53) xor (item shr 3)) and 0xff)
    let h = sipHash24_64(htK0, htK1, shortKey)
    let b = int(h and 63'u64)
    buckets[b] += 1'u16
    digest = mix64(digest, h)

  for i in 0 ..< 64:
    digest = mix64(digest, uint64(buckets[i]))

  digest

{.pop.}
