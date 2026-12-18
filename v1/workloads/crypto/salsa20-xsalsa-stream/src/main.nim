{.push checks: off.}

import salsa20

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc mix64(acc, val: uint64): uint64 {.inline.} =
  var a = acc xor val
  a *= 0x9e3779b97f4a7c15'u64
  a = a xor (a shr 30)
  a *= 0xbf58476d1ce4e5b9'u64
  a xor (a shr 27)

proc hexVal(c: char): uint8 =
  if c >= '0' and c <= '9': uint8(ord(c) - ord('0'))
  elif c >= 'a' and c <= 'f': uint8(ord(c) - ord('a') + 10)
  elif c >= 'A' and c <= 'F': uint8(ord(c) - ord('A') + 10)
  else: 0'u8

proc decodeHex(s: string, dst: var openArray[uint8]) =
  for i in 0 ..< dst.len:
    dst[i] = (hexVal(s[i * 2]) shl 4) or hexVal(s[i * 2 + 1])

proc eqBytes(a, b: openArray[uint8]): bool =
  if a.len != b.len: return false
  var d = 0'u8
  for i in 0 ..< a.len:
    d = d or (a[i] xor b[i])
  d == 0'u8

proc fillBytes(dst: var openArray[uint8], rng: var uint64) =
  var w = 0'u64
  for i in 0 ..< dst.len:
    if (i and 7) == 0:
      w = splitmix64(rng)
    dst[i] = uint8(w and 0xff'u64)
    w = w shr 8

proc verifyVectors(): bool =
  # 1. eSTREAM Salsa20/20 Set 1, Vector 0
  var k1: array[32, uint8]
  var iv1: array[8, uint8]
  k1[0] = 0x80'u8
  var blk: array[64, uint8]
  var exp16: array[16, uint8]
  decodeHex("e3be8fdd8beca2e3ea8ef9475b29a6e7", exp16)
  salsa20Block(k1, iv1, 0'u64, blk)
  if not eqBytes(blk.toOpenArray(0, 15), exp16):
    return false

  # 2. NaCl crypto_core_hsalsa20 reference test vector
  var hKey: array[32, uint8]
  var hNonce: array[16, uint8]
  var hOut: array[32, uint8]
  var expH: array[32, uint8]
  decodeHex("1b27556473e985d462cd51197a9a46c76009549eac6474f206c4ee0844f68389", hKey)
  decodeHex("69696ee955b62b73cd62bda875fc73d6", hNonce)
  decodeHex("dc908dda0b9344a953629b733820778880f3ceb421bb61b91cbd4c3e66256ce4", expH)
  hsalsa20Subkey(hKey, hNonce, hOut)
  if not eqBytes(hOut, expH):
    return false

  true

proc benchmark*(): uint64 {.exportc.} =
  if not verifyVectors():
    return 0xDEAD0001'u64

  const msgLens: array[6, int] = [63, 64, 129, 512, 1024, 4096]
  var rng = 0x243f6a8885a308d3'u64
  var acc = 0xcbf29ce484222325'u64

  var key: array[32, uint8]
  var nonce: array[24, uint8]
  var subkey: array[32, uint8]
  var pt: array[4096, uint8]
  var ct: array[4096, uint8]
  var rt: array[4096, uint8]
  var seekCt: array[256, uint8]

  for round in 0 ..< 16:
    fillBytes(key, rng)
    fillBytes(nonce, rng)

    hsalsa20Subkey(key, nonce.toOpenArray(0, 15), subkey)
    for i in 0 ..< 4:
      var w = 0'u64
      for b in 0 ..< 8:
        w = (w shl 8) or uint64(subkey[i * 8 + b])
      acc = mix64(acc, w)

    for mIdx in 0 ..< msgLens.len:
      let n = msgLens[mIdx]
      fillBytes(pt.toOpenArray(0, n - 1), rng)

      # Encrypt with XSalsa20
      xsalsa20Xor(key, nonce, 0'u64, pt.toOpenArray(0, n - 1), ct.toOpenArray(0, n - 1))
      # Decrypt (XOR involution)
      xsalsa20Xor(key, nonce, 0'u64, ct.toOpenArray(0, n - 1), rt.toOpenArray(0, n - 1))
      if not eqBytes(pt.toOpenArray(0, n - 1), rt.toOpenArray(0, n - 1)):
        return 0xDEAD0002'u64 or uint64((round shl 8) or mIdx)

      # Verify counter-seek equivalence at block 3 (byte offset 192) for large messages
      if n >= 512:
        xsalsa20Xor(key, nonce, 3'u64, pt.toOpenArray(192, 447), seekCt)
        if not eqBytes(seekCt, ct.toOpenArray(192, 447)):
          return 0xDEAD0003'u64 or uint64((round shl 8) or mIdx)

      var i = 0
      while i + 8 <= n:
        let w = uint64(ct[i]) or (uint64(ct[i + 1]) shl 8) or
                (uint64(ct[i + 2]) shl 16) or (uint64(ct[i + 3]) shl 24) or
                (uint64(ct[i + 4]) shl 32) or (uint64(ct[i + 5]) shl 40) or
                (uint64(ct[i + 6]) shl 48) or (uint64(ct[i + 7]) shl 56)
        acc = mix64(acc, w)
        i += 8
      while i < n:
        acc = mix64(acc, uint64(ct[i]))
        i += 1

  acc
