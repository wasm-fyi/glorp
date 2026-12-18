{.push checks: off.}

import bitstream

const
  SKIP_INTERVAL* = 32
  MAX_ANCHORS* = 64
  MAX_LIST_LEN* = 1536

type
  SkipAnchor* = object
    docId*: uint32
    bitOffset*: uint32

  EncodedList* = object
    count*: int
    k*: int
    baseByte*: int
    totalBits*: uint32
    anchorCount*: int
    anchors*: array[MAX_ANCHORS, SkipAnchor]

proc chooseOptimalK*(docs: openArray[uint32], n: int): int =
  if n <= 0:
    return 0
  var bestK = 0
  var bestCost = 0x7FFFFFFF'u64
  for k in 0 .. 18:
    var cost = 0'u64
    var prev = 0'u32
    for i in 0 ..< n:
      let gap = if i == 0: docs[0] else: docs[i] - prev - 1'u32
      cost += uint64(gap shr uint32(k)) + 1'u64 + uint64(k)
      prev = docs[i]
      if cost >= bestCost:
        break
    if cost < bestCost:
      bestCost = cost
      bestK = k
  bestK

proc encodePostingList*(docs: openArray[uint32], n: int, buf: ptr BitStreamBuf,
                        startByte: int, meta: var EncodedList): int =
  let k = chooseOptimalK(docs, n)
  meta.count = n
  meta.k = k
  meta.baseByte = startByte
  meta.anchorCount = 0

  var bw: BitWriter
  initWriter(bw, buf, startByte)
  let mask = if k == 0: 0'u32 else: (1'u32 shl uint32(k)) - 1'u32

  var prev = 0'u32
  for i in 0 ..< n:
    let d = docs[i]
    let gap = if i == 0: d else: d - prev - 1'u32
    let q = gap shr uint32(k)
    let r = gap and mask
    bw.writeUnary(q)
    if k > 0:
      bw.writeBits(r, k)
    if (i mod SKIP_INTERVAL) == 0 and meta.anchorCount < MAX_ANCHORS:
      meta.anchors[meta.anchorCount] = SkipAnchor(docId: d, bitOffset: bw.bitPos)
      inc meta.anchorCount
    prev = d

  meta.totalBits = bw.bitPos
  bw.flush()

proc decodeAll*(meta: EncodedList, buf: ptr BitStreamBuf, outDocs: var openArray[uint32]): int =
  var br: BitReader
  initReader(br, buf, meta.baseByte, meta.totalBits)
  var prev = 0'u32
  for i in 0 ..< meta.count:
    let q = br.readUnary()
    let r = if meta.k > 0: br.readBits(meta.k) else: 0'u32
    let gap = (q shl uint32(meta.k)) or r
    let d = if i == 0: gap else: prev + 1'u32 + gap
    outDocs[i] = d
    prev = d
  meta.count
