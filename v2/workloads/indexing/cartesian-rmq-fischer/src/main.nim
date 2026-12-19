import fischer_heun

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for _ in 0 ..< 8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  x

proc xorshift32(s: uint32): uint32 {.inline.} =
  var x = s
  x = x xor (x shl 13)
  x = x xor (x shr 17)
  x = x xor (x shl 5)
  x

proc synthesizeInput(idx: var RmqIndex) =
  var rng = 0x9E3779B9'u32
  # Multi-regime 32,768-element array exercising all canonical Cartesian tree shapes & tie-breaking
  for i in 0 ..< N:
    rng = xorshift32(rng)
    let blockKind = (i shr 6) and 3
    if blockKind == 0:
      # Pseudo-random signed values
      idx.arr[i] = cast[int32](rng) shr 12
    elif blockKind == 1:
      # Sawtooth ascending/descending ramps with ties
      idx.arr[i] = int32(((i * 17) mod 53) - 26)
    elif blockKind == 2:
      # Sinusoidal-like parabolic valley + random dips
      let d = int32((i and 63) - 32)
      idx.arr[i] = d * d - int32(rng and 15'u32)
    else:
      # High-tie quantized plateau (tests strict leftmost tie-breaking!)
      idx.arr[i] = int32((rng and 7'u32)) - 4

proc bruteRMQ(idx: RmqIndex, l, r: int32): int32 =
  var best = l
  var bestVal = idx.arr[l]
  for i in (l + 1) .. r:
    if idx.arr[i] < bestVal:
      bestVal = idx.arr[i]
      best = i
  best

proc benchmark*(): uint64 {.exportc.} =
  synthesizeInput(gIdx)
  buildFischerHeun(gIdx)

  var hash = 14695981039346656037'u64
  hash = fnv1a64(hash, uint64(gIdx.distinctTypes))

  # Fold macro-block minima using SIMD-friendly linear sweep
  var macroCheck: int64 = 0
  for b in 0 ..< NumBlocks:
    macroCheck += int64(gIdx.arr[gIdx.blockMinIdx[b]])
  hash = fnv1a64(hash, cast[uint64](macroCheck))

  var rng = 0xCAFE1234'u32
  let numQueries = 2048

  for q in 0 ..< numQueries:
    rng = xorshift32(rng)
    let a = int32(rng mod uint32(N))
    rng = xorshift32(rng)
    var b: int32
    if (q and 3) == 0:
      # Micro-block local query (tests intra-block Four-Russians LUT)
      let span = int32(rng and 7'u32)
      b = min(int32(N - 1), a + span)
    elif (q and 3) == 1:
      # Adjacent 2-block boundary query (no middle macro-blocks)
      b = min(int32(N - 1), a + 8 + int32(rng and 7'u32))
    else:
      # Wide cross-macro query
      b = int32(rng mod uint32(N))

    let l = min(a, b)
    let r = max(a, b)
    let ans = queryRMQ(gIdx, l, r)

    # Verify first 256 queries bit-exactly against linear scan (including leftmost ties!)
    if q < 256:
      let refAns = bruteRMQ(gIdx, l, r)
      if ans != refAns:
        return 0xBAD0000000000000'u64 or uint64(q)

    hash = fnv1a64(hash, uint64(ans))
    hash = fnv1a64(hash, cast[uint64](int64(gIdx.arr[ans])))

  hash
