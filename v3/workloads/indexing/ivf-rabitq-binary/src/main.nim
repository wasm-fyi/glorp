import rabitq_types, rabitq_index

proc glorp_heap_reset() {.importc, cdecl.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc rabitq_digest_simd(buf: pointer, len: int32): uint32 {.importc, cdecl.}

proc fnvMix(h: uint64, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorp_heap_reset()

  let summary = runRabitqWorkload()

  let entryBytes = NUM_VECS * sizeof(RabitqEntry)
  let xxh = XXH64(addr gEntries[0], csize_t(entryBytes), 0x52414249545133'u64)
  let simdH = rabitq_digest_simd(addr gEntries[0], int32(entryBytes))

  var h = 14695981039346656037'u64
  h = fnvMix(h, xxh)
  h = fnvMix(h, uint64(simdH))
  h = fnvMix(h, summary.totalScanned)
  h = fnvMix(h, summary.recallHits)
  h = fnvMix(h, summary.clusterDigest)
  h = fnvMix(h, summary.queryDigest)
  h
