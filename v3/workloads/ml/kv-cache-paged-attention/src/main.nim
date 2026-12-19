import block_allocator
import prefix_cache
import paged_attn

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}

proc mix64(h, v: uint64): uint64 =
  (h xor v) * 1099511628211'u64

proc makePrompt(systemSeed: int32, sysLen, userLen: int32, reqIdx: int32): seq[int32] =
  result = newSeq[int32](int(sysLen + userLen))
  for i in 0 ..< int(sysLen):
    result[i] = 1000'i32 + ((systemSeed * 131 + i * 17) mod 500)
  for i in 0 ..< int(userLen):
    result[int(sysLen) + i] = 2000'i32 + ((reqIdx * 97 + i * 29) mod 900)

proc runWorkload(): uint64 =
  var pool = initBlockPool()
  var seqs = newSeq[SequenceState]()
  var digest = 0xCBF29CE484222325'u64

  # 6 requests sharing 2 long system prompts (triggers prefix cache hits + partial blocks)
  for r in 0 ..< 6'i32:
    let sysId = r mod 2'i32
    let prompt = makePrompt(sysId + 1, 48'i32, 12'i32 + (r mod 3) * 3'i32, r)
    seqs.add(pool.createPrefillSequence(r, prompt))

  # Fork 4 beam-search children from requests 0 and 1 (shared CoW block tables)
  seqs.add(pool.forkSequence(seqs[0], 10'i32))
  seqs.add(pool.forkSequence(seqs[0], 11'i32))
  seqs.add(pool.forkSequence(seqs[1], 12'i32))
  seqs.add(pool.forkSequence(seqs[1], 13'i32))

  var outAttn = newSeq[float32](int(NumQHeads * HeadDim))
  var accScratch = newSeq[float32](int(HeadDim))
  var qBuf = newSeq[int64](int(NumQHeads * HeadDim))

  # Run 12 autoregressive decode steps across all 10 active sequences
  for step in 0 ..< 12'i32:
    for si in 0 ..< seqs.len:
      seqs[si].buildQueryForStep(step)
      pool.runPagedAttentionStep(seqs[si], outAttn, accScratch)

      var bestDim = 0'i32
      var bestVal = -1e30'f32
      for i in 0 ..< int(NumQHeads * HeadDim):
        let v = outAttn[i]
        qBuf[i] = int64(v * 100000.0'f32)
        if v > bestVal:
          bestVal = v
          bestDim = int32(i)

      let nextTok = 3000'i32 + ((bestDim * 31 + step * 13 + int32(si) * 7) mod 1024)
      pool.appendDecodedToken(seqs[si], nextTok)
      digest = mix64(digest, paXxh64(unsafeAddr qBuf[0], csize_t(qBuf.len * sizeof(int64)), uint64(step * 16 + si)))

    # Retire and free 2 sequences mid-flight at step 6 to verify block reclamation
    if step == 6'i32:
      pool.freeSequence(seqs[2])
      pool.freeSequence(seqs[5])

  # Free all remaining sequences and assert zero physical block leaks
  for si in 0 ..< seqs.len:
    if seqs[si].blockTable.len > 0:
      pool.freeSequence(seqs[si])

  digest = mix64(digest, uint64(pool.prefixHits))
  digest = mix64(digest, uint64(pool.cowCopies))
  digest = mix64(digest, uint64(pool.allocCount))
  digest = mix64(digest, uint64(pool.freeStack.len))
  digest

proc benchmark*(): uint64 {.exportc.} =
  glorpHeapReset()
  runWorkload()
