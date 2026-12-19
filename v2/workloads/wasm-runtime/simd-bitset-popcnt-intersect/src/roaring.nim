{.push checks: off.}

import std/bitops

const
  CHUNK_BITS* = 65536
  CHUNK_BYTES* = 8192 # 65536 / 8 = 8192 bytes (512 v128 lanes)
  ARRAY_THRESHOLD* = 4096

type
  ContainerKind* = enum
    ckArray
    ckBitset

  RoaringContainer* = object
    key*: uint16
    card*: uint32
    case kind*: ContainerKind
    of ckArray:
      vals*: seq[uint16]
    of ckBitset:
      bits*: seq[uint8]

  RoaringBitmap* = object
    containers*: seq[RoaringContainer]

proc simd_bitset_popcnt(buf: ptr uint8, n_bytes: int32): uint32 {.importc.}
proc simd_bitset_and_popcnt(a, b, dst: ptr uint8, n_bytes: int32): uint32 {.importc.}
proc simd_bitset_or_popcnt(a, b, dst: ptr uint8, n_bytes: int32): uint32 {.importc.}
proc simd_bitset_xor_popcnt(a, b, dst: ptr uint8, n_bytes: int32): uint32 {.importc.}
proc simd_bitset_andnot_popcnt(a, b, dst: ptr uint8, n_bytes: int32): uint32 {.importc.}

proc makeBitsetContainer*(key: uint16): RoaringContainer =
  result = RoaringContainer(key: key, card: 0, kind: ckBitset, bits: newSeq[uint8](CHUNK_BYTES))

proc makeArrayContainer*(key: uint16): RoaringContainer =
  result = RoaringContainer(key: key, card: 0, kind: ckArray, vals: @[])

proc setBit*(c: var RoaringContainer, lo: uint16) {.inline.} =
  if c.kind == ckBitset:
    let byteIdx = int(lo shr 3)
    let mask = uint8(1'u8 shl (lo and 7'u16))
    if (c.bits[byteIdx] and mask) == 0:
      c.bits[byteIdx] = c.bits[byteIdx] or mask
      inc c.card
  else:
    c.vals.add(lo)
    inc c.card

proc refreshCardinality*(c: var RoaringContainer) =
  if c.kind == ckBitset:
    c.card = simd_bitset_popcnt(addr c.bits[0], int32(CHUNK_BYTES))
  else:
    c.card = uint32(c.vals.len)

proc toBitset*(c: RoaringContainer): RoaringContainer =
  if c.kind == ckBitset:
    return c
  result = makeBitsetContainer(c.key)
  for v in c.vals:
    let byteIdx = int(v shr 3)
    let mask = uint8(1'u8 shl (v and 7'u16))
    result.bits[byteIdx] = result.bits[byteIdx] or mask
  result.card = simd_bitset_popcnt(addr result.bits[0], int32(CHUNK_BYTES))

proc toArray*(c: RoaringContainer): RoaringContainer =
  if c.kind == ckArray:
    return c
  result = makeArrayContainer(c.key)
  for byteIdx in 0 ..< CHUNK_BYTES:
    var b = c.bits[byteIdx]
    while b != 0:
      let bit = countTrailingZeroBits(b)
      result.vals.add(uint16((byteIdx shl 3) + bit))
      b = b and (b - 1'u8)
  result.card = uint32(result.vals.len)

proc bitsetTest*(bits: openArray[uint8], lo: uint16): bool {.inline.} =
  let byteIdx = int(lo shr 3)
  let mask = uint8(1'u8 shl (lo and 7'u16))
  (bits[byteIdx] and mask) != 0

proc intersectContainers*(a, b: RoaringContainer, outKey: uint16): RoaringContainer =
  if a.kind == ckBitset and b.kind == ckBitset:
    var tmp = newSeq[uint8](CHUNK_BYTES)
    let c = simd_bitset_and_popcnt(unsafeAddr a.bits[0], unsafeAddr b.bits[0], addr tmp[0], int32(CHUNK_BYTES))
    if c <= uint32(ARRAY_THRESHOLD):
      var bc = RoaringContainer(key: outKey, card: c, kind: ckBitset, bits: move(tmp))
      return toArray(bc)
    return RoaringContainer(key: outKey, card: c, kind: ckBitset, bits: move(tmp))
  elif a.kind == ckArray and b.kind == ckBitset:
    result = makeArrayContainer(outKey)
    for v in a.vals:
      if bitsetTest(b.bits, v):
        result.vals.add(v)
    result.card = uint32(result.vals.len)
  elif a.kind == ckBitset and b.kind == ckArray:
    result = makeArrayContainer(outKey)
    for v in b.vals:
      if bitsetTest(a.bits, v):
        result.vals.add(v)
    result.card = uint32(result.vals.len)
  else:
    result = makeArrayContainer(outKey)
    var i = 0
    var j = 0
    while i < a.vals.len and j < b.vals.len:
      let va = a.vals[i]
      let vb = b.vals[j]
      if va == vb:
        result.vals.add(va)
        inc i
        inc j
      elif va < vb:
        inc i
      else:
        inc j
    result.card = uint32(result.vals.len)

proc unionContainers*(a, b: RoaringContainer, outKey: uint16): RoaringContainer =
  let ba = if a.kind == ckBitset: a else: toBitset(a)
  let bb = if b.kind == ckBitset: b else: toBitset(b)
  var tmp = newSeq[uint8](CHUNK_BYTES)
  let c = simd_bitset_or_popcnt(unsafeAddr ba.bits[0], unsafeAddr bb.bits[0], addr tmp[0], int32(CHUNK_BYTES))
  if c <= uint32(ARRAY_THRESHOLD):
    var bc = RoaringContainer(key: outKey, card: c, kind: ckBitset, bits: move(tmp))
    return toArray(bc)
  return RoaringContainer(key: outKey, card: c, kind: ckBitset, bits: move(tmp))

proc xorCardContainers*(a, b: RoaringContainer): uint32 =
  let ba = if a.kind == ckBitset: a else: toBitset(a)
  let bb = if b.kind == ckBitset: b else: toBitset(b)
  simd_bitset_xor_popcnt(unsafeAddr ba.bits[0], unsafeAddr bb.bits[0], nil, int32(CHUNK_BYTES))

proc andNotCardContainers*(a, b: RoaringContainer): uint32 =
  let ba = if a.kind == ckBitset: a else: toBitset(a)
  let bb = if b.kind == ckBitset: b else: toBitset(b)
  simd_bitset_andnot_popcnt(unsafeAddr ba.bits[0], unsafeAddr bb.bits[0], nil, int32(CHUNK_BYTES))

proc intersectBitmaps*(a, b: RoaringBitmap): RoaringBitmap =
  result = RoaringBitmap(containers: @[])
  var i = 0
  var j = 0
  while i < a.containers.len and j < b.containers.len:
    let ka = a.containers[i].key
    let kb = b.containers[j].key
    if ka == kb:
      let inter = intersectContainers(a.containers[i], b.containers[j], ka)
      if inter.card > 0:
        result.containers.add(inter)
      inc i
      inc j
    elif ka < kb:
      inc i
    else:
      inc j

proc unionBitmaps*(a, b: RoaringBitmap): RoaringBitmap =
  result = RoaringBitmap(containers: @[])
  var i = 0
  var j = 0
  while i < a.containers.len and j < b.containers.len:
    let ka = a.containers[i].key
    let kb = b.containers[j].key
    if ka == kb:
      result.containers.add(unionContainers(a.containers[i], b.containers[j], ka))
      inc i
      inc j
    elif ka < kb:
      result.containers.add(a.containers[i])
      inc i
    else:
      result.containers.add(b.containers[j])
      inc j
  while i < a.containers.len:
    result.containers.add(a.containers[i])
    inc i
  while j < b.containers.len:
    result.containers.add(b.containers[j])
    inc j
