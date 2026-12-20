import bitstream, vitter_tree, corpus

var
  gSrc: array[CORPUS_LEN, uint8]
  gDec: array[CORPUS_LEN, uint8]
  gTree: VitterTree
  gWriter: BitWriter
  gReader: BitReader

proc fnvU64(h: uint64, v: uint64): uint64 {.inline.} =
  result = (h xor v) * 1099511628211'u64

proc fnvBytes(h0: uint64, data: openArray[uint8], n: uint32): uint64 =
  var h = h0
  for i in 0'u32 ..< n:
    h = (h xor uint64(data[i])) * 1099511628211'u64
  result = h

proc runVitterPass(n: uint32, checkEvery: uint32, hashAcc: uint64): uint64 =
  initVitterTree(gTree)
  initBitWriter(gWriter)

  for i in 0'u32 ..< n:
    encodeSymbol(gTree, gWriter, gSrc[i])
    if (i and checkEvery) == 0'u32:
      verifySiblingProperty(gTree)
  verifySiblingProperty(gTree)

  let compBytes = flushBits(gWriter)
  let encSwaps = gTree.swapCount
  let encSlides = gTree.slideCount
  let encSpawns = gTree.spawnCount

  # Calculate external path length weighted sum on final encoder tree
  var weightedPathLen = 0'u64
  for s in 0 ..< ALPHABET_SIZE:
    let nodeIdx = gTree.symNode[s]
    if nodeIdx >= 0'i32:
      var depth = 0'u64
      var cur = nodeIdx
      while cur != ROOT_IDX:
        cur = gTree.nodes[cur].parent
        inc depth
      weightedPathLen += depth * uint64(gTree.nodes[nodeIdx].weight)

  # Exact decode & verify byte-for-byte match
  initVitterTree(gTree)
  initBitReader(gReader, compBytes)
  var mismatches = 0'u32
  for i in 0'u32 ..< n:
    let sym = decodeSymbol(gTree, gReader, gWriter.buf)
    gDec[i] = sym
    if sym != gSrc[i]:
      inc mismatches
  verifySiblingProperty(gTree)

  if mismatches != 0'u32:
    wasmTrap()

  var h = hashAcc
  h = fnvU64(h, uint64(compBytes))
  h = fnvU64(h, uint64(encSwaps))
  h = fnvU64(h, uint64(encSlides))
  h = fnvU64(h, uint64(encSpawns))
  h = fnvU64(h, weightedPathLen)
  h = fnvBytes(h, gWriter.buf, compBytes)
  h = fnvBytes(h, gDec, n)
  result = h

proc benchmark(): uint64 {.exportc.} =
  var h = 14695981039346656037'u64

  fillProseLogs(gSrc, uint32(CORPUS_LEN))
  h = runVitterPass(uint32(CORPUS_LEN), 63'u32, h)

  fillSkewedTelemetry(gSrc, uint32(CORPUS_LEN))
  h = runVitterPass(uint32(CORPUS_LEN), 63'u32, h)

  fillShiftingPhase(gSrc, uint32(CORPUS_LEN))
  h = runVitterPass(uint32(CORPUS_LEN), 63'u32, h)

  result = h
