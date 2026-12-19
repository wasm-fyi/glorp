import lamport, rga

proc glorp_heap_reset() {.importc: "glorp_heap_reset", cdecl.}
proc simd_hash_text(buf: ptr uint8, length: csize_t, seed: uint64): uint64 {.importc: "simd_hash_text", cdecl.}

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9E3779B97F4A7C15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc fnv1a64(h: uint64, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc makeWord(rng: var uint64, length: int): seq[uint8] =
  result = newSeq[uint8](length)
  for i in 0 ..< length:
    if i == length - 1:
      result[i] = uint8(' ')
    else:
      let r = splitmix64(rng)
      result[i] = uint8(ord('a') + int(r mod 26'u64))

proc runCollaborativeSession(): uint64 =
  var rng = 0x5247415F43524454'u64
  var h = 14695981039346656037'u64
  const NumPeers = 4

  var docs: array[NumPeers, RgaDoc]
  for p in 0 ..< NumPeers:
    docs[p] = initRgaDoc(uint16(p + 1))

  # Seed document from peer 0 and broadcast to all peers
  let seedStr = "Collaborative RGA CRDT Document: "
  var seedBytes = newSeq[uint8](seedStr.len)
  for i in 0 ..< seedStr.len:
    seedBytes[i] = uint8(seedStr[i])
  let seedOps = localInsert(docs[0], 0'u32, seedBytes)
  for p in 1 ..< NumPeers:
    for op in seedOps:
      applyOp(docs[p], op)

  # 6 rounds of concurrent editing + out-of-order op broadcast
  for round in 0 ..< 6:
    var roundOps: seq[tuple[sender: int, op: RgaOp]] = @[]
    for p in 0 ..< NumPeers:
      for edit in 0 ..< 14:
        let r = splitmix64(rng)
        let vis = docs[p].visibleCount
        if (edit mod 4 == 3) and vis > 24'u32:
          let pos = uint32(r mod uint64(vis - 6'u32))
          let delLen = uint32(1 + int((r shr 16) mod 5'u64))
          let ops = localDelete(docs[p], pos, delLen)
          for op in ops:
            roundOps.add((p, op))
        else:
          let pos = if vis == 0'u32: 0'u32 else: uint32(r mod uint64(vis + 1'u32))
          let wlen = 4 + int((r shr 20) mod 11'u64)
          let word = makeWord(rng, wlen)
          let ops = localInsert(docs[p], pos, word)
          for op in ops:
            roundOps.add((p, op))

    # Deliver roundOps to each peer in a distinct deterministic permutation
    for p in 0 ..< NumPeers:
      var perm = newSeq[int](roundOps.len)
      for i in 0 ..< roundOps.len:
        perm[i] = i
      # Fisher-Yates shuffle seeded per (round, peer)
      var prng = 0xA1B2C3D4E5F60001'u64 + uint64(round * 17 + p * 31)
      var idx = perm.len - 1
      while idx > 0:
        let j = int(splitmix64(prng) mod uint64(idx + 1))
        swap(perm[idx], perm[j])
        dec(idx)
      for k in perm:
        let item = roundOps[k]
        if item.sender != p:
          applyOp(docs[p], item.op)

    # Check convergence after each round
    let refText = materialize(docs[0])
    for p in 1 ..< NumPeers:
      if docs[p].pending.len != 0:
        return 0xDEAD1000'u64 + uint64(p)
      let peerText = materialize(docs[p])
      if peerText.len != refText.len:
        return 0xDEAD2000'u64 + uint64(p)
      for i in 0 ..< refText.len:
        if peerText[i] != refText[i]:
          return 0xDEAD3000'u64 + uint64(i)

    h = fnv1a64(h, uint64(refText.len))
    if refText.len > 0:
      h = simd_hash_text(addr refText[0], csize_t(refText.len), h)

  h = fnv1a64(h, uint64(docs[0].visibleCount))
  h = fnv1a64(h, uint64(docs[0].tombstones))
  h = fnv1a64(h, uint64(docs[0].splitCount))
  h = fnv1a64(h, uint64(docs[0].nodes.len))
  h

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  runCollaborativeSession()
