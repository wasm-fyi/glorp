import hot_types
import hot_tree

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state = state + 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc synthKey(rng: var uint64, idx: uint32, buf: ptr UncheckedArray[uint8]): uint32 =
  const prefixes: array[6, cstring] = [
    "idx/hot/node/", "idx/hot/leaf/", "kv/tenant01/", "kv/tenant02/",
    "rpc/v2/auth/", "rpc/v2/query/"
  ]
  let p = prefixes[idx mod 6'u32]
  var n = 0'u32
  var j = 0
  while p[j] != '\0':
    buf[n] = uint8(p[j])
    n = n + 1'u32
    j = j + 1
  let r = splitmix64(rng)
  # Add both dense sequential bits and sparse random suffixes
  for s in 0'u32 ..< 4'u32:
    let b = uint8((idx shr (s * 4'u32)) and 0x0F'u32)
    buf[n] = if b < 10'u8: uint8('0') + b else: uint8('a') + (b - 10'u8)
    n = n + 1'u32
  buf[n] = uint8('-')
  n = n + 1'u32
  let extra = 6'u32 + uint32(r mod 8'u64)
  for k in 0'u32 ..< extra:
    let sym = uint32((r shr ((k and 7'u32) * 5'u32)) xor uint64(idx + k * 13'u32)) mod 36'u32
    buf[n] = if sym < 10'u32: uint8('0') + uint8(sym) else: uint8('a') + uint8(sym - 10'u32)
    n = n + 1'u32
  return n

proc runHotWorkload*(): uint64 =
  glorp_heap_reset()
  var t = initHotTree(3600'u32, 262144'u32)
  var rng = 0x4077_2026_1234_5678'u64
  var kbuf: array[64, uint8]
  let kptr = cast[ptr UncheckedArray[uint8]](addr kbuf[0])

  const N = 3200'u32
  var inserted = 0'u64
  for i in 0'u32 ..< N:
    let len = synthKey(rng, i, kptr)
    let val = (uint64(i) shl 32) xor xxh64(kptr, csize_t(len), 0x12345678'u64)
    if hotInsert(t, kptr, len, val):
      inserted = inserted + 1'u64

  # Update subset and verify all lookups
  rng = 0x4077_2026_1234_5678'u64
  var hits = 0'u64
  var valXor = 0'u64
  for i in 0'u32 ..< N:
    let len = synthKey(rng, i, kptr)
    var expected = (uint64(i) shl 32) xor xxh64(kptr, csize_t(len), 0x12345678'u64)
    if (i and 7'u32) == 0'u32:
      expected = expected xor 0xCAFEBABE11223344'u64
      discard hotInsert(t, kptr, len, expected)
    var got = 0'u64
    if hotLookup(t, kptr, len, got) and got == expected:
      hits = hits + 1'u64
      valXor = valXor xor got

  # Negative lookups
  var misses = 0'u64
  const mstr: cstring = "zzz/missing/hot/"
  for i in 0'u32 ..< 256'u32:
    var mbuf: array[24, uint8]
    for j in 0 ..< 16: mbuf[j] = uint8(mstr[j])
    mbuf[16] = uint8('a') + uint8(i and 15'u32)
    mbuf[17] = uint8('0') + uint8((i shr 4) and 7'u32)
    var dummy = 0'u64
    if not hotLookup(t, cast[ptr UncheckedArray[uint8]](addr mbuf[0]), 18'u32, dummy):
      misses = misses + 1'u64

  var dfsCount = 0'u32
  var sortedOk = 0'u32
  var maxH = 0'u32
  let dfsDigest = hotVerifyOrdered(t, dfsCount, sortedOk, maxH)

  var summary: array[10, uint64]
  summary[0] = inserted
  summary[1] = hits
  summary[2] = misses
  summary[3] = uint64(dfsCount)
  summary[4] = uint64(sortedOk)
  summary[5] = uint64(maxH)
  summary[6] = uint64(t.numNodes)
  summary[7] = uint64(t.splits)
  summary[8] = valXor
  summary[9] = dfsDigest

  return xxh64(addr summary[0], csize_t(sizeof(summary)), 0x4077_721E_9E37_79B9'u64)
