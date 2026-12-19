{.push checks: off.}

import scan_ffi

proc glorp_heap_reset() {.importc.}

var
  gInput: array[ARRAY_LEN, int32]
  gCopy: array[ARRAY_LEN, int32]
  gInclusive: array[ARRAY_LEN, int32]
  gExclusive: array[ARRAY_LEN, int32]
  gFlags: array[ARRAY_LEN, int32]
  gOffsets: array[ARRAY_LEN, int32]
  gCompacted: array[ARRAY_LEN, int32]
  gScratch: array[BLOCK_SCRATCH, int32]
  gHist: array[HIST_LEN, int32]
  gHistOffsets: array[HIST_LEN, int32]

proc mix64(x_in: uint64): uint64 {.inline.} =
  var x = x_in + 0x9e3779b97f4a7c15'u64
  x = (x xor (x shr 30)) * 0xbf58476d1ce4e5b9'u64
  x = (x xor (x shr 27)) * 0x94d049bb133111eb'u64
  return x xor (x shr 31)

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()

  var h = 14695981039346656037'u64
  var rng = 0x424C454C4C4F4348'u64

  for round in 0 ..< 6:
    for i in 0 ..< ARRAY_LEN:
      rng = mix64(rng)
      gInput[i] = int32((rng and 0xFF'u64)) - 96

    # Bulk-memory copy + inclusive & exclusive SIMD128 Blelloch scan
    simd_bulk_copy_i32(addr gCopy[0], addr gInput[0], int32(ARRAY_LEN))
    simd_inclusive_scan_i32(addr gCopy[0], addr gInclusive[0], addr gScratch[0], int32(ARRAY_LEN))
    simd_exclusive_scan_i32(addr gCopy[0], addr gExclusive[0], addr gScratch[0], int32(ARRAY_LEN))

    # Verify exact scalar prefix sum on round 0 across all elements
    if round == 0:
      var running: int32 = 0
      for i in 0 ..< ARRAY_LEN:
        if gExclusive[i] != running:
          return 0xdead0001'u64
        running += gInput[i]
        if gInclusive[i] != running:
          return 0xdead0002'u64

    # Stream compaction of elements > 64 using SIMD128 flag mask + Blelloch prefix offsets
    let kept = simd_stream_compact_gt_i32(
      addr gCopy[0], addr gCompacted[0], addr gFlags[0],
      addr gOffsets[0], addr gScratch[0], int32(ARRAY_LEN), 64
    )

    # Histogram of compacted values followed by exclusive Blelloch offset table
    for i in 0 ..< HIST_LEN:
      gHist[i] = 0
    for i in 0 ..< int(kept):
      let b = int(uint32(gCompacted[i]) and uint32(HIST_LEN - 1))
      inc gHist[b]
    simd_exclusive_scan_i32(addr gHist[0], addr gHistOffsets[0], addr gScratch[0], int32(HIST_LEN))

    h = fnv64(h, uint64(uint32(gInclusive[ARRAY_LEN - 1])))
    h = fnv64(h, uint64(uint32(kept)))
    for i in countup(0, ARRAY_LEN - 1, 128):
      h = fnv64(h, uint64(uint32(gInclusive[i])) xor (uint64(uint32(gExclusive[i])) shl 32))
    for i in countup(0, HIST_LEN - 1, 16):
      h = fnv64(h, uint64(uint32(gHistOffsets[i])))

  return mix64(h)
