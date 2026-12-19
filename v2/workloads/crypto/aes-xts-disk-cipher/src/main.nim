import xts

proc glorp_heap_reset() {.importc.}

var
  gKey: array[32, uint8]
  gPt: array[1024, uint8]
  gCt: array[1024, uint8]
  gDec: array[1024, uint8]
  gXts: XtsKey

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
  var rng = 0x1619ae5875'u64
  var h = 14695981039346656037'u64

  # Deterministic 256-bit XTS key (Key1 || Key2)
  for i in 0 ..< 32:
    gKey[i] = uint8(splitmix64(rng) and 0xff'u64)
  xtsInit(gXts, gKey)

  # Encrypt & decrypt 16 disk sectors of 512 bytes (standard sector)
  # plus partial-block sizes (517, 523, 527, 1019) exercising CTS
  const lengths = [512, 512, 517, 512, 523, 512, 527, 1019]
  for round in 0 ..< 16:
    let sz = lengths[round and 7]
    for i in 0 ..< sz:
      gPt[i] = uint8((splitmix64(rng) shr 8) and 0xff'u64)

    let sectorIdx = uint64(0x1000 + round * 17)
    xtsEncrypt(gXts, sectorIdx, addr gPt[0], addr gCt[0], sz)
    xtsDecrypt(gXts, sectorIdx, addr gCt[0], addr gDec[0], sz)

    var ok = 1'u64
    for i in 0 ..< sz:
      if gDec[i] != gPt[i]:
        ok = 0'u64
      h = fnv64(h, uint64(gCt[i]))
    h = fnv64(h, ok)

  # Verify tweak sensitivity: decrypting with wrong sector index must differ
  xtsDecrypt(gXts, 0x9999'u64, addr gCt[0], addr gDec[0], 512)
  var diff = 0'u64
  for i in 0 ..< 512:
    if gDec[i] != gPt[i]:
      diff = 1'u64
  h = fnv64(h, diff)

  result = h
