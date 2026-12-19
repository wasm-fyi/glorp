import fastpfor

proc glorp_heap_reset() {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc xorshift32(s: var uint32): uint32 {.inline.} =
  var x = s
  x = x xor (x shl 13)
  x = x xor (x shr 17)
  x = x xor (x shl 5)
  s = x
  x

proc makeClusteredPostings(n: int): seq[uint32] =
  result = newSeq[uint32](n)
  var rng = 0xCAFE1234'u32
  var doc = 100'u32
  for i in 0 ..< n:
    let r = xorshift32(rng)
    let gap = if (i and 127) == 77 or (i and 127) == 19:
      # Sparse high-bit outlier gap triggering FastPFOR exception segregation
      10000'u32 + (r and 0xFFFF'u32)
    elif (r and 15'u32) == 0'u32:
      32'u32 + (r and 0xFF'u32)
    else:
      1'u32 + (r and 7'u32)
    doc += gap
    result[i] = doc

proc makeZipfianValues(n: int): seq[uint32] =
  result = newSeq[uint32](n)
  var rng = 0x98765432'u32
  for i in 0 ..< n:
    let r = xorshift32(rng)
    if (r and 63'u32) == 0'u32:
      result[i] = (r and 0x3FFFFF'u32) + 50000'u32
    elif (r and 7'u32) == 0'u32:
      result[i] = r and 0xFFF'u32
    else:
      result[i] = r and 0x3F'u32

proc makeHighBitUniform(n: int): seq[uint32] =
  result = newSeq[uint32](n)
  var rng = 0x13572468'u32
  for i in 0 ..< n:
    let r = xorshift32(rng)
    result[i] = if (i and 31) == 5: r and 0x0FFFFFFF'u32 else: r and 0x7FFFF'u32

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  var h = 14695981039346656037'u64

  let corpora = [
    (makeClusteredPostings(4096 + 37), true),
    (makeZipfianValues(4096 + 13), false),
    (makeHighBitUniform(2048 + 91), false),
  ]

  for idx, entry in corpora:
    let data = entry[0]
    let useDelta = entry[1]
    let encoded = encodeFastPfor(data, useDelta)
    let decoded = decodeFastPfor(encoded)

    if decoded.len != data.len:
      return 0xDEAD0000'u64 or uint64(idx)

    for i in 0 ..< data.len:
      if decoded[i] != data[i]:
        return 0xDEAD1000'u64 or uint64(i)
      h = fnv64(h, uint64(decoded[i]))

    h = fnv64(h, uint64(encoded.packedWords.len))
    h = fnv64(h, uint64(encoded.excPositions.len))
    for w in encoded.packedWords:
      h = fnv64(h, uint64(w))
    for m in encoded.metas:
      h = fnv64(h, (uint64(m.baseBit) shl 16) or (uint64(m.maxBit) shl 8) or uint64(m.excCount))

  result = h
