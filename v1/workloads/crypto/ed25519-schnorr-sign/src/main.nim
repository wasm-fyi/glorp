{.push checks: off.}

import ed25519

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc fillBytes(dst: var openArray[uint8], rng: var uint64) =
  var w = 0'u64
  for i in 0 ..< dst.len:
    if (i and 7) == 0:
      w = splitmix64(rng)
    dst[i] = uint8(w and 0xff'u64)
    w = w shr 8

proc fnv1aBytes(hIn: uint64, data: openArray[uint8]): uint64 {.inline.} =
  var h = hIn
  for i in 0 ..< data.len:
    h = h xor uint64(data[i])
    h = h * 1099511628211'u64
  h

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
  var d: uint8 = 0
  for i in 0 ..< a.len:
    d = d or (a[i] xor b[i])
  d == 0'u8

proc verifyRfc8032Vectors(): bool =
  # RFC 8032 Section 7.1 Test Vector 1 (empty message)
  var seed: array[32, uint8]
  var expectedPk: array[32, uint8]
  var expectedSig: array[64, uint8]
  var pk: array[32, uint8]
  var sk: array[64, uint8]
  var sig: array[64, uint8]

  decodeHex("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60", seed)
  decodeHex("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a", expectedPk)
  decodeHex("e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b", expectedSig)

  ed25519KeypairFromSeed(seed, pk, sk)
  if not eqBytes(pk, expectedPk): return false
  var emptyMsg: array[0, uint8]
  ed25519Sign(emptyMsg, sk, sig)
  if not eqBytes(sig, expectedSig): return false
  if not ed25519Verify(emptyMsg, pk, sig): return false

  # RFC 8032 Section 7.1 Test Vector 2 (1-byte message 0x72)
  decodeHex("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb", seed)
  decodeHex("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c", expectedPk)
  decodeHex("92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00", expectedSig)

  ed25519KeypairFromSeed(seed, pk, sk)
  if not eqBytes(pk, expectedPk): return false
  let msg2: array[1, uint8] = [0x72'u8]
  ed25519Sign(msg2, sk, sig)
  if not eqBytes(sig, expectedSig): return false
  if not ed25519Verify(msg2, pk, sig): return false

  # RFC 8032 Section 7.1 Test Vector 3 (2-byte message 0xaf82)
  decodeHex("c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7", seed)
  decodeHex("fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025", expectedPk)
  decodeHex("6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a", expectedSig)

  ed25519KeypairFromSeed(seed, pk, sk)
  if not eqBytes(pk, expectedPk): return false
  let msg3: array[2, uint8] = [0xaf'u8, 0x82'u8]
  ed25519Sign(msg3, sk, sig)
  if not eqBytes(sig, expectedSig): return false
  if not ed25519Verify(msg3, pk, sig): return false

  true

proc addLToS(sig: var array[64, uint8]) =
  const L: array[32, uint8] = [
    0xed'u8, 0xd3'u8, 0xf5'u8, 0x5c'u8, 0x1a'u8, 0x63'u8, 0x12'u8, 0x58'u8,
    0xd6'u8, 0x9c'u8, 0xf7'u8, 0xa2'u8, 0xde'u8, 0xf9'u8, 0xde'u8, 0x14'u8,
    0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8,
    0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x00'u8, 0x10'u8
  ]
  var carry: uint16 = 0
  for i in 0 ..< 32:
    let sum = uint16(sig[32 + i]) + uint16(L[i]) + carry
    sig[32 + i] = uint8(sum and 0xff'u16)
    carry = sum shr 8

proc benchmark*(): uint64 {.exportc.} =
  if not verifyRfc8032Vectors():
    return 0xDEAD803200000001'u64

  const msgLens: array[6, int] = [0, 17, 64, 128, 255, 512]
  var rng = 0x8032E25519C0A11'u64
  var seed: array[32, uint8]
  var pk: array[32, uint8]
  var sk: array[64, uint8]
  var sig: array[64, uint8]
  var badSig: array[64, uint8]
  var msg: array[512, uint8]

  var digest = 14695981039346656037'u64
  var checks = 0'u64

  for kp in 0 ..< 4:
    fillBytes(seed, rng)
    ed25519KeypairFromSeed(seed, pk, sk)
    digest = fnv1aBytes(digest, pk)

    for mIdx in 0 ..< msgLens.len:
      let n = msgLens[mIdx]
      if n > 0:
        fillBytes(msg.toOpenArray(0, n - 1), rng)

      ed25519Sign(msg.toOpenArray(0, n - 1), sk, sig)
      if not ed25519Verify(msg.toOpenArray(0, n - 1), pk, sig):
        return 0xDEAD803200000002'u64
      checks += 1

      # 1. Non-canonical S + L malleability must be rejected
      badSig = sig
      addLToS(badSig)
      if ed25519Verify(msg.toOpenArray(0, n - 1), pk, badSig):
        return 0xDEAD803200000003'u64
      checks += 1

      # 2. Tampered S bit must be rejected
      badSig = sig
      badSig[32 + (mIdx * 5)] = badSig[32 + (mIdx * 5)] xor 0x01'u8
      if ed25519Verify(msg.toOpenArray(0, n - 1), pk, badSig):
        return 0xDEAD803200000004'u64
      checks += 1

      # 3. Tampered message must be rejected
      if n > 0:
        msg[n div 2] = msg[n div 2] xor 0x80'u8
        if ed25519Verify(msg.toOpenArray(0, n - 1), pk, sig):
          return 0xDEAD803200000005'u64
        msg[n div 2] = msg[n div 2] xor 0x80'u8
        checks += 1

      digest = fnv1aBytes(digest, sig)

  digest xor (checks shl 32)
