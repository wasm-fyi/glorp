import jh512_api

proc fnvMix64(h: uint64, v: uint64): uint64 =
  var x = (h xor v) * 1099511628211'u64
  x = x xor (x shr 29)
  x

proc foldDigest(h: uint64, d: openArray[uint8]): uint64 =
  var acc = h
  for i in 0 ..< d.len:
    acc = (acc xor uint64(d[i])) * 1099511628211'u64
  acc

proc verifyVectors(): uint64 =
  var okFlags = 0'u64
  var d0: array[64, uint8]
  var emptyBuf: array[0, uint8]
  jh512Hash(emptyBuf, d0)
  # Official JH-512("") prefix & suffix: 96102575 89729d5b ... e12b56d9
  if d0[0] == 0x96'u8 and d0[1] == 0x10'u8 and d0[2] == 0x25'u8 and d0[3] == 0x75'u8 and
     d0[62] == 0x56'u8 and d0[63] == 0xd9'u8:
    okFlags = okFlags or 1'u64

  var abc = [0x61'u8, 0x62'u8, 0x63'u8]
  var d1: array[64, uint8]
  jh512Hash(abc, d1)
  # Official JH-512("abc") prefix & suffix: b99e1b01 2bce60c2 ... 91787cb7
  if d1[0] == 0xb9'u8 and d1[1] == 0x9e'u8 and d1[2] == 0x1b'u8 and d1[3] == 0x01'u8 and
     d1[62] == 0x7c'u8 and d1[63] == 0xb7'u8:
    okFlags = okFlags or 2'u64

  if okFlags != 3'u64:
    # Self-check failed: return deterministic error sentinel without trapping
    return 0'u64

  var acc = fnvMix64(14695981039346656037'u64, okFlags)
  acc = foldDigest(acc, d0)
  acc = foldDigest(acc, d1)
  acc

proc runMerkleAndHmac(): uint64 =
  const numLeaves = 16
  var leaves: array[numLeaves, array[64, uint8]]
  var payload: array[512, uint8]
  var rng = 0x9e3779b97f4a7c15'u64

  for leafIdx in 0 ..< numLeaves:
    let msgLen = 17 + ((leafIdx * 29) mod 490)
    for j in 0 ..< msgLen:
      rng = rng * 6364136223846793005'u64 + 1442695040888963407'u64
      payload[j] = uint8((rng shr 32) and 0xff'u64)
    # Streaming multi-chunk update to exercise buffer boundary handling
    var ctx: Jh512Ctx
    ctx.init()
    var pos = 0
    var chunk = 13
    while pos < msgLen:
      let take = min(chunk, msgLen - pos)
      ctx.update(payload.toOpenArray(pos, pos + take - 1))
      pos += take
      chunk = (chunk * 3 + 7) mod 71 + 5
    ctx.final(leaves[leafIdx])

  # Binary Merkle tree reduction over JH-512
  var level: array[numLeaves, array[64, uint8]] = leaves
  var width = numLeaves
  var pairBuf: array[128, uint8]
  while width > 1:
    let half = width div 2
    for i in 0 ..< half:
      for k in 0 ..< 64:
        pairBuf[k] = level[2 * i][k]
        pairBuf[64 + k] = level[2 * i + 1][k]
      jh512Hash(pairBuf, level[i])
    width = half

  # Chain HMAC-JH-512 across 8 key/message iterations
  var key: array[32, uint8]
  for i in 0 ..< 32:
    key[i] = level[0][i]
  var mac: array[64, uint8]
  for round in 0 ..< 8:
    hmacJh512(key, level[0], mac)
    for i in 0 ..< 32:
      key[i] = mac[i]

  var h = foldDigest(14695981039346656037'u64, level[0])
  h = foldDigest(h, mac)
  h

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  jh512_c_init_tables()
  let v = verifyVectors()
  if v == 0'u64:
    return 0'u64
  let m = runMerkleAndHmac()
  fnvMix64(v, m)
