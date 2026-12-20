import bitpack, for_codec

var
  gSrc: array[MAX_ELEMS, uint32]
  gDeltaBuf: array[MAX_ELEMS, uint32]
  gDec: array[MAX_ELEMS, uint32]
  gArch: ForArchive

proc fnvU64(h: uint64, v: uint64): uint64 {.inline.} =
  result = (h xor v) * 1099511628211'u64

proc splitmix(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  result = z xor (z shr 31)

proc fillClusteredTimestamps(n: uint32) =
  var rng = 0x1234_5678_9ABC_DEF0'u64
  var cur = 1_700_000_000'u32
  for i in 0'u32 ..< n:
    let frame = i shr 6
    if (i and 63'u32) == 0'u32:
      # Frame-level jump + occasional constant plateau frame
      if (frame and 7'u32) == 3'u32:
        cur += 100_000'u32
      else:
        cur += 250'u32 + uint32(splitmix(rng) and 0x7FF'u64)
    if (frame and 7'u32) == 3'u32:
      gSrc[i] = cur # 0-bit constant frame
    elif (frame and 3'u32) == 1'u32:
      # Unsorted tight cluster within 5 bits
      gSrc[i] = cur + uint32(splitmix(rng) and 31'u64)
    elif (frame and 7'u32) == 6'u32:
      # Wide 18-bit span frame
      gSrc[i] = cur + uint32(splitmix(rng) and 0x3FFFF'u64)
    else:
      # 9-bit noisy range
      gSrc[i] = cur + uint32(splitmix(rng) and 511'u64)

proc fillMonotonicDocIds(n: uint32) =
  var rng = 0xCAFE_BABE_DEAD_BEEF'u64
  var docId = 1000'u32
  for i in 0'u32 ..< n:
    let r = splitmix(rng)
    let gap =
      if (r and 63'u64) == 0'u64: 1'u32 + uint32(r shr 48) # occasional big gap
      else: 1'u32 + uint32(r and 15'u64)
    docId += gap
    gSrc[i] = docId

proc wasmTrap() {.importc: "__builtin_trap", nodecl, noreturn.}

proc verifyForRun(data: openArray[uint32], n: uint32, hashAcc: uint64): uint64 =
  encodeFor(gArch, data, n)
  decodeFor(gArch, gDec)

  var mismatches = 0'u32
  for i in 0'u32 ..< n:
    if gDec[i] != data[i]:
      inc mismatches

  # Verify O(1) random-access decode across every frame
  var randMismatches = 0'u32
  var probe = 5'u32
  while probe < n:
    let v = randomAccessFor(gArch, probe)
    if v != data[probe]:
      inc randMismatches
    probe += 17'u32

  if mismatches != 0'u32 or randMismatches != 0'u32 or gArch.writer.wordCount >= n:
    wasmTrap()

  var h = hashAcc
  h = fnvU64(h, uint64(gArch.writer.wordCount))
  h = fnvU64(h, uint64(mismatches))
  h = fnvU64(h, uint64(randMismatches))
  for f in 0'u32 ..< gArch.frameCount:
    h = fnvU64(h, uint64(gArch.frames[f].minBase))
    h = fnvU64(h, uint64(gArch.frames[f].bitWidth))
  for w in 0'u32 ..< gArch.writer.wordCount:
    h = fnvU64(h, uint64(gArch.writer.words[w]))
  for i in 0'u32 ..< n:
    h = fnvU64(h, uint64(gDec[i]))
  result = h

proc benchmark(): uint64 {.exportc.} =
  var h = 14695981039346656037'u64

  # Workload A: Direct Frame-of-Reference (FOR) on clustered 32-bit telemetry
  fillClusteredTimestamps(uint32(MAX_ELEMS))
  h = verifyForRun(gSrc, uint32(MAX_ELEMS), h)

  # Workload B: Delta + FOR on monotonic inverted-index docIDs
  fillMonotonicDocIds(uint32(MAX_ELEMS))
  var prev = 0'u32
  for i in 0'u32 ..< uint32(MAX_ELEMS):
    gDeltaBuf[i] = gSrc[i] - prev
    prev = gSrc[i]
  h = verifyForRun(gDeltaBuf, uint32(MAX_ELEMS), h)

  # Reconstruct prefix sum from decoded deltas and verify against original docIDs
  var acc = 0'u32
  var deltaErrs = 0'u32
  for i in 0'u32 ..< uint32(MAX_ELEMS):
    acc += gDec[i]
    if acc != gSrc[i]:
      inc deltaErrs
  if deltaErrs != 0'u32:
    wasmTrap()
  h = fnvU64(h, uint64(deltaErrs))

  result = h
