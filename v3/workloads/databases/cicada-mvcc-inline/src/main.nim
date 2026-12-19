# Cicada In-Memory Optimistic MVCC Benchmark Entry Point
import cicada_types, cicada_engine, cicada_workload

proc glorp_heap_reset() {.importc, cdecl.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc cicada_state_digest_simd(buf: pointer, len: int32): uint32 {.importc, cdecl.}

var gSnapshotBuf: array[NUM_TUPLES * 32, uint8]

proc storeU64Le(dst: ptr uint8, off: int, v: uint64) {.inline.} =
  let p = cast[ptr array[8, uint8]](cast[uint](dst) + uint(off))
  for b in 0 ..< 8:
    p[b] = uint8((v shr (b * 8)) and 0xFF'u64)

proc fnvMix(h: uint64, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorp_heap_reset()

  let summary = runCicadaWorkload(1800'u64)

  # Strict serializability invariant: total balance across all 128 tuples MUST remain 128 * 10000!
  if summary.totalBalance != int64(NUM_TUPLES) * 10000'i64:
    return 0xDEAD000100000000'u64 or uint64(summary.totalBalance and 0xFFFFFFFF'i64)

  # Sanity: verify both inline fast-path hits AND real aborts/backoff/GC happened
  if summary.commits < 1800'u64 or summary.inlineHits == 0'u64 or summary.aborts == 0'u64 or summary.gcReclaimed == 0'u64:
    return 0xDEAD000200000000'u64 or (summary.aborts and 0xFFFF'u64)

  # Verify per-tuple checksum consistency & serialize final state
  for i in 0 ..< NUM_TUPLES:
    let p = gTuples[i].latest.payload
    if gTuples[i].latest.status != VS_COMMITTED:
      return 0xDEAD000300000000'u64 or uint64(i)
    if p.checksum != (uint64(p.balance) xor p.tag):
      return 0xDEAD000400000000'u64 or uint64(i)
    let base = i * 32
    storeU64Le(addr gSnapshotBuf[0], base + 0, uint64(p.balance))
    storeU64Le(addr gSnapshotBuf[0], base + 8, uint64(p.txCount))
    storeU64Le(addr gSnapshotBuf[0], base + 16, p.tag)
    storeU64Le(addr gSnapshotBuf[0], base + 24, gTuples[i].latest.wts)

  let xxh = XXH64(addr gSnapshotBuf[0], csize_t(NUM_TUPLES * 32), 0xC1CADA_2026'u64)
  let simdH = cicada_state_digest_simd(addr gSnapshotBuf[0], int32(NUM_TUPLES * 32))

  var h = 14695981039346656037'u64
  h = fnvMix(h, xxh)
  h = fnvMix(h, uint64(simdH))
  h = fnvMix(h, summary.commits)
  h = fnvMix(h, summary.aborts)
  h = fnvMix(h, summary.inlineHits)
  h = fnvMix(h, summary.chainWalks)
  h = fnvMix(h, summary.gcReclaimed)
  h = fnvMix(h, uint64(summary.totalBalance))
  h = fnvMix(h, uint64(summary.totalTxCount))
  h
