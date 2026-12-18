{.push checks: off.}

type
  SipState* = object
    v0*, v1*, v2*, v3*: uint64

proc rotl64(x: uint64, b: uint64): uint64 {.inline.} =
  (x shl b) or (x shr (64'u64 - b))

proc sipRound*(s: var SipState) {.inline.} =
  s.v0 += s.v1
  s.v1 = rotl64(s.v1, 13)
  s.v1 = s.v1 xor s.v0
  s.v0 = rotl64(s.v0, 32)

  s.v2 += s.v3
  s.v3 = rotl64(s.v3, 16)
  s.v3 = s.v3 xor s.v2

  s.v0 += s.v3
  s.v3 = rotl64(s.v3, 21)
  s.v3 = s.v3 xor s.v0

  s.v2 += s.v1
  s.v1 = rotl64(s.v1, 17)
  s.v1 = s.v1 xor s.v2
  s.v2 = rotl64(s.v2, 32)

proc loadLe64*(data: openArray[uint8], off: int): uint64 {.inline.} =
  uint64(data[off]) or
    (uint64(data[off + 1]) shl 8) or
    (uint64(data[off + 2]) shl 16) or
    (uint64(data[off + 3]) shl 24) or
    (uint64(data[off + 4]) shl 32) or
    (uint64(data[off + 5]) shl 40) or
    (uint64(data[off + 6]) shl 48) or
    (uint64(data[off + 7]) shl 56)

proc sipHashCore(
  k0, k1: uint64;
  data: openArray[uint8];
  cRounds, dRounds: int;
  is128: bool;
  outLo, outHi: var uint64
) =
  var s: SipState
  s.v0 = 0x736f6d6570736575'u64 xor k0
  s.v1 = 0x646f72616e646f6d'u64 xor k1
  s.v2 = 0x6c7967656e657261'u64 xor k0
  s.v3 = 0x7465646279746573'u64 xor k1
  if is128:
    s.v1 = s.v1 xor 0xee'u64

  let n = data.len
  var i = 0
  while i + 8 <= n:
    let m = loadLe64(data, i)
    s.v3 = s.v3 xor m
    for _ in 0 ..< cRounds:
      sipRound(s)
    s.v0 = s.v0 xor m
    i += 8

  var b = uint64(n and 0xff) shl 56
  let rem = n - i
  for j in 0 ..< rem:
    b = b or (uint64(data[i + j]) shl uint64(j * 8))

  s.v3 = s.v3 xor b
  for _ in 0 ..< cRounds:
    sipRound(s)
  s.v0 = s.v0 xor b

  if is128:
    s.v2 = s.v2 xor 0xee'u64
  else:
    s.v2 = s.v2 xor 0xff'u64

  for _ in 0 ..< dRounds:
    sipRound(s)
  outLo = s.v0 xor s.v1 xor s.v2 xor s.v3

  if is128:
    s.v1 = s.v1 xor 0xdd'u64
    for _ in 0 ..< dRounds:
      sipRound(s)
    outHi = s.v0 xor s.v1 xor s.v2 xor s.v3
  else:
    outHi = 0'u64

proc sipHash24_64*(k0, k1: uint64; data: openArray[uint8]): uint64 =
  var hi: uint64 = 0
  sipHashCore(k0, k1, data, 2, 4, false, result, hi)

proc sipHash24_128*(k0, k1: uint64; data: openArray[uint8]; outLo, outHi: var uint64) =
  sipHashCore(k0, k1, data, 2, 4, true, outLo, outHi)

proc sipHash13_64*(k0, k1: uint64; data: openArray[uint8]): uint64 =
  var hi: uint64 = 0
  sipHashCore(k0, k1, data, 1, 3, false, result, hi)

proc sipHash13_128*(k0, k1: uint64; data: openArray[uint8]; outLo, outHi: var uint64) =
  sipHashCore(k0, k1, data, 1, 3, true, outLo, outHi)

{.pop.}
