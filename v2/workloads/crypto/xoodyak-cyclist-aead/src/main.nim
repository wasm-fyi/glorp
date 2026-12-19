import cyclist

proc glorp_heap_reset() {.importc.}

var
  gKey: array[16, uint8]
  gNonce: array[16, uint8]
  gAd: array[128, uint8]
  gPt: array[4096, uint8]
  gCt: array[4096, uint8]
  gDec: array[4096, uint8]

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  var rng = 0x700d7a4c7c1157'u64
  var h = 14695981039346656037'u64

  for i in 0 ..< 16:
    gKey[i] = uint8(splitmix64(rng) and 0xff'u64)
    gNonce[i] = uint8(splitmix64(rng) and 0xff'u64)

  # 1. Xoodyak Hash mode across boundary sizes + Ratchet test
  var digest: array[32, uint8]
  var hashBuf: array[256, uint8]
  for i in 0 ..< 256:
    hashBuf[i] = uint8((i * 43 + 7) and 0xff)

  const hashLens = [0, 1, 15, 16, 17, 64, 256]
  for l in hashLens:
    if l == 0:
      var emptyMsg: array[0, uint8]
      xoodyakHash(emptyMsg, digest)
    else:
      xoodyakHash(hashBuf.toOpenArray(0, l - 1), digest)
    for b in digest:
      h = fnv64(h, uint64(b))

  # 2. Xoodyak Cyclist AEAD encrypt, decrypt, tag verification, and tamper rejection
  const msgLens = [0, 1, 23, 24, 25, 127, 512, 2048, 4096]
  const adLens  = [0, 7, 16, 44, 45, 64, 96, 128, 33]

  for idx in 0 ..< msgLens.len:
    let mlen = msgLens[idx]
    let alen = adLens[idx]
    for i in 0 ..< mlen:
      gPt[i] = uint8((splitmix64(rng) shr 8) and 0xff'u64)
    for i in 0 ..< alen:
      gAd[i] = uint8((splitmix64(rng) shr 16) and 0xff'u64)

    var tag: array[16, uint8]
    xoodyakEncrypt(gKey, gNonce, gAd.toOpenArray(0, alen - 1), addr gPt[0], addr gCt[0], mlen, tag)
    let ok = xoodyakDecrypt(gKey, gNonce, gAd.toOpenArray(0, alen - 1), addr gCt[0], addr gDec[0], mlen, tag)
    if not ok:
      return 0xDEAD0001'u64

    for i in 0 ..< mlen:
      if gDec[i] != gPt[i]:
        return 0xDEAD0002'u64
      h = fnv64(h, uint64(gCt[i]))

    for b in tag:
      h = fnv64(h, uint64(b))

    # Tampered tag must fail authentication
    var badTag = tag
    badTag[0] = badTag[0] xor 0x01'u8
    if xoodyakDecrypt(gKey, gNonce, gAd.toOpenArray(0, alen - 1), addr gCt[0], addr gDec[0], mlen, badTag):
      return 0xDEAD0003'u64

    gNonce[0] = gNonce[0] xor tag[0]

  # 3. Keyed ratchet forward-secrecy session
  var cyc: Cyclist
  var sessId = [0x41'u8, 0x45, 0x41, 0x44]
  cyclistInitKeyed(cyc, gKey, sessId)
  var outKey: array[32, uint8]
  for step in 0 ..< 8:
    cyclistAbsorb(cyc, gNonce)
    cyclistRatchet(cyc)
    cyclistSqueeze(cyc, outKey)
    for b in outKey:
      h = fnv64(h, uint64(b))

  result = h
