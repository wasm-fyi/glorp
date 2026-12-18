{.push checks: off.}

type
  SalsaMatrix* = array[16, uint32]

const
  Sigma0 = 0x61707865'u32
  Sigma1 = 0x3320646e'u32
  Sigma2 = 0x79622d32'u32
  Sigma3 = 0x6b206574'u32

proc rotl32(v: uint32, n: uint32): uint32 {.inline.} =
  (v shl n) or (v shr (32'u32 - n))

proc loadLE32(src: openArray[uint8], off: int): uint32 {.inline.} =
  uint32(src[off]) or
    (uint32(src[off + 1]) shl 8) or
    (uint32(src[off + 2]) shl 16) or
    (uint32(src[off + 3]) shl 24)

proc storeLE32(dst: var openArray[uint8], off: int, v: uint32) {.inline.} =
  dst[off] = uint8(v and 0xff'u32)
  dst[off + 1] = uint8((v shr 8) and 0xff'u32)
  dst[off + 2] = uint8((v shr 16) and 0xff'u32)
  dst[off + 3] = uint8((v shr 24) and 0xff'u32)

proc quarterRound(x: var SalsaMatrix, a, b, c, d: int) {.inline.} =
  x[b] = x[b] xor rotl32(x[a] + x[d], 7'u32)
  x[c] = x[c] xor rotl32(x[b] + x[a], 9'u32)
  x[d] = x[d] xor rotl32(x[c] + x[b], 13'u32)
  x[a] = x[a] xor rotl32(x[d] + x[c], 18'u32)

proc salsa20Permute(x: var SalsaMatrix) {.inline.} =
  for _ in 0 ..< 10:
    # Column rounds
    quarterRound(x, 0, 4, 8, 12)
    quarterRound(x, 5, 9, 13, 1)
    quarterRound(x, 10, 14, 2, 6)
    quarterRound(x, 15, 3, 7, 11)
    # Row rounds
    quarterRound(x, 0, 1, 2, 3)
    quarterRound(x, 5, 6, 7, 4)
    quarterRound(x, 10, 11, 8, 9)
    quarterRound(x, 15, 12, 13, 14)

proc initMatrix(key: openArray[uint8], n0, n1, n2, n3: uint32): SalsaMatrix {.inline.} =
  var m: SalsaMatrix
  m[0] = Sigma0
  m[1] = loadLE32(key, 0)
  m[2] = loadLE32(key, 4)
  m[3] = loadLE32(key, 8)
  m[4] = loadLE32(key, 12)
  m[5] = Sigma1
  m[6] = n0
  m[7] = n1
  m[8] = n2
  m[9] = n3
  m[10] = Sigma2
  m[11] = loadLE32(key, 16)
  m[12] = loadLE32(key, 20)
  m[13] = loadLE32(key, 24)
  m[14] = loadLE32(key, 28)
  m[15] = Sigma3
  m

proc salsa20Block*(key: openArray[uint8], nonce8: openArray[uint8],
                   counter: uint64, outBlock: var array[64, uint8]) =
  let cLo = uint32(counter and 0xffffffff'u64)
  let cHi = uint32(counter shr 32)
  let orig = initMatrix(key, loadLE32(nonce8, 0), loadLE32(nonce8, 4), cLo, cHi)
  var x = orig
  salsa20Permute(x)
  for i in 0 ..< 16:
    storeLE32(outBlock, i * 4, x[i] + orig[i])

proc hsalsa20Subkey*(key: openArray[uint8], nonce16: openArray[uint8],
                     subkey: var array[32, uint8]) =
  var x = initMatrix(
    key,
    loadLE32(nonce16, 0),
    loadLE32(nonce16, 4),
    loadLE32(nonce16, 8),
    loadLE32(nonce16, 12)
  )
  salsa20Permute(x)
  storeLE32(subkey, 0, x[0])
  storeLE32(subkey, 4, x[5])
  storeLE32(subkey, 8, x[10])
  storeLE32(subkey, 12, x[15])
  storeLE32(subkey, 16, x[6])
  storeLE32(subkey, 20, x[7])
  storeLE32(subkey, 24, x[8])
  storeLE32(subkey, 28, x[9])

proc salsa20Xor*(key: openArray[uint8], nonce8: openArray[uint8],
                 initialCounter: uint64, input: openArray[uint8],
                 output: var openArray[uint8]) =
  var blockBuf: array[64, uint8]
  var counter = initialCounter
  var off = 0
  let total = input.len
  while off < total:
    salsa20Block(key, nonce8, counter, blockBuf)
    var chunk = total - off
    if chunk > 64:
      chunk = 64
    for i in 0 ..< chunk:
      output[off + i] = input[off + i] xor blockBuf[i]
    off += chunk
    counter += 1'u64

proc xsalsa20Xor*(key: openArray[uint8], nonce24: openArray[uint8],
                  initialCounter: uint64, input: openArray[uint8],
                  output: var openArray[uint8]) =
  var subkey: array[32, uint8]
  hsalsa20Subkey(key, nonce24.toOpenArray(0, 15), subkey)
  salsa20Xor(subkey, nonce24.toOpenArray(16, 23), initialCounter, input, output)
