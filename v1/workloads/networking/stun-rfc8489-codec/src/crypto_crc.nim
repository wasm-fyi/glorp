{.push checks: off.}

# IEEE 802.3 CRC-32 and RFC 2104 HMAC-SHA1 for STUN RFC 8489 FINGERPRINT & MESSAGE-INTEGRITY

var gCrcTable: array[256, uint32]
var gCrcInit: bool = false

proc ensureCrc32Table() =
  if gCrcInit:
    return
  for i in 0'u32 ..< 256'u32:
    var c = i
    for _ in 0 ..< 8:
      if (c and 1'u32) != 0'u32:
        c = 0xEDB88320'u32 xor (c shr 1)
      else:
        c = c shr 1
    gCrcTable[i] = c
  gCrcInit = true

proc crc32Ieee*(data: openArray[uint8]; count: int): uint32 =
  ensureCrc32Table()
  var crc = 0xFFFFFFFF'u32
  for i in 0 ..< count:
    let b = uint32(data[i])
    crc = gCrcTable[(crc xor b) and 0xFF'u32] xor (crc shr 8)
  crc xor 0xFFFFFFFF'u32

proc rotl32(x: uint32; n: int): uint32 {.inline.} =
  (x shl n) or (x shr (32 - n))

proc sha1*(data: openArray[uint8]; dataLen: int; outDigest: var array[20, uint8]) =
  var h0 = 0x67452301'u32
  var h1 = 0xEFCDAB89'u32
  var h2 = 0x98BADCFE'u32
  var h3 = 0x10325476'u32
  var h4 = 0xC3D2E1F0'u32

  var blockBuf: array[64, uint8]
  var w: array[80, uint32]

  let totalBlocks = (dataLen + 9 + 63) div 64
  for bIdx in 0 ..< totalBlocks:
    for i in 0 ..< 64:
      let pos = bIdx * 64 + i
      if pos < dataLen:
        blockBuf[i] = data[pos]
      elif pos == dataLen:
        blockBuf[i] = 0x80'u8
      else:
        blockBuf[i] = 0'u8

    if bIdx == totalBlocks - 1:
      let bitLen = uint64(dataLen) * 8'u64
      for k in 0 ..< 8:
        blockBuf[56 + k] = uint8((bitLen shr uint64((7 - k) * 8)) and 0xFF'u64)

    for i in 0 ..< 16:
      let o = i * 4
      w[i] = (uint32(blockBuf[o]) shl 24) or
             (uint32(blockBuf[o + 1]) shl 16) or
             (uint32(blockBuf[o + 2]) shl 8) or
             uint32(blockBuf[o + 3])
    for i in 16 ..< 80:
      w[i] = rotl32(w[i - 3] xor w[i - 8] xor w[i - 14] xor w[i - 16], 1)

    var a = h0
    var b = h1
    var c = h2
    var d = h3
    var e = h4

    for i in 0 ..< 80:
      var f: uint32
      var k: uint32
      if i < 20:
        f = (b and c) or ((not b) and d)
        k = 0x5A827999'u32
      elif i < 40:
        f = b xor c xor d
        k = 0x6ED9EBA1'u32
      elif i < 60:
        f = (b and c) or (b and d) or (c and d)
        k = 0x8F1BBCDC'u32
      else:
        f = b xor c xor d
        k = 0xCA62C1D6'u32

      let temp = rotl32(a, 5) + f + e + k + w[i]
      e = d
      d = c
      c = rotl32(b, 30)
      b = a
      a = temp

    h0 += a
    h1 += b
    h2 += c
    h3 += d
    h4 += e

  let hs = [h0, h1, h2, h3, h4]
  for i in 0 ..< 5:
    outDigest[i * 4 + 0] = uint8((hs[i] shr 24) and 0xFF'u32)
    outDigest[i * 4 + 1] = uint8((hs[i] shr 16) and 0xFF'u32)
    outDigest[i * 4 + 2] = uint8((hs[i] shr 8) and 0xFF'u32)
    outDigest[i * 4 + 3] = uint8(hs[i] and 0xFF'u32)

proc hmacSha1*(key: openArray[uint8]; keyLen: int;
               msg: openArray[uint8]; msgLen: int;
               outMac: var array[20, uint8]) =
  var kBlock: array[64, uint8]
  if keyLen > 64:
    var kh: array[20, uint8]
    sha1(key, keyLen, kh)
    for i in 0 ..< 20:
      kBlock[i] = kh[i]
  else:
    for i in 0 ..< keyLen:
      kBlock[i] = key[i]

  var innerBuf: array[640, uint8]
  for i in 0 ..< 64:
    innerBuf[i] = kBlock[i] xor 0x36'u8
  let mLen = if msgLen > 576: 576 else: msgLen
  for i in 0 ..< mLen:
    innerBuf[64 + i] = msg[i]

  var innerHash: array[20, uint8]
  sha1(innerBuf, 64 + mLen, innerHash)

  var outerBuf: array[84, uint8]
  for i in 0 ..< 64:
    outerBuf[i] = kBlock[i] xor 0x5C'u8
  for i in 0 ..< 20:
    outerBuf[64 + i] = innerHash[i]

  sha1(outerBuf, 84, outMac)
