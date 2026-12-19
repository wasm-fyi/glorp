## FastPFOR128 codec: chooses optimal bit-width per 128-integer block,
## packs low bits horizontally with SIMD128 BP128, and segregates overflow
## exceptions into bit-width-indexed exception page arrays.

proc bp128_pack_simd*(inp: ptr uint32, outp: ptr uint32, bit: cint) {.importc.}
proc bp128_unpack_simd*(inp: ptr uint32, outp: ptr uint32, bit: cint) {.importc.}
proc bp128_delta_simd*(inp: ptr uint32, outp: ptr uint32, count: cint, initOffset: uint32) {.importc.}
proc bp128_prefix_sum_simd*(inp: ptr uint32, outp: ptr uint32, count: cint, initOffset: uint32) {.importc.}

const BlockSize* = 128

type
  BlockMeta* = object
    baseBit*: uint8
    maxBit*: uint8
    excCount*: uint8

  FastPforStream* = object
    elemCount*: int
    useDelta*: bool
    metas*: seq[BlockMeta]
    packedWords*: seq[uint32]
    excPositions*: seq[uint8]
    excPages*: array[33, seq[uint32]]
    excPacked*: array[33, seq[uint32]]
    excPageLens*: array[33, int]
    tailValues*: seq[uint32]

proc bitWidth32(v: uint32): int {.inline.} =
  var x = v
  var bits = 0
  while x != 0'u32:
    inc bits
    x = x shr 1
  bits

proc chooseBestBaseBit(blockBuf: array[BlockSize, uint32]): tuple[baseBit, maxBit, excCount: int] =
  var freq: array[33, int]
  var maxB = 0
  for i in 0 ..< BlockSize:
    let b = bitWidth32(blockBuf[i])
    inc freq[b]
    if b > maxB:
      maxB = b

  if maxB == 0:
    return (0, 0, 0)

  var bestB = maxB
  var bestCost = BlockSize * maxB
  var bestExc = 0
  var excAbove = 0

  var b = maxB - 1
  while b >= 0:
    excAbove += freq[b + 1]
    let excWidth = maxB - b
    let cost = BlockSize * b + excAbove * (8 + excWidth)
    if cost < bestCost:
      bestCost = cost
      bestB = b
      bestExc = excAbove
    dec b

  (bestB, maxB, bestExc)

proc packExceptionPage(vals: seq[uint32], eb: int): seq[uint32] =
  if vals.len == 0 or eb <= 0:
    return @[]
  let numBlocks = (vals.len + BlockSize - 1) div BlockSize
  result = newSeq[uint32](numBlocks * 4 * eb)
  var buf: array[BlockSize, uint32]
  for blk in 0 ..< numBlocks:
    for i in 0 ..< BlockSize:
      let idx = blk * BlockSize + i
      buf[i] = if idx < vals.len: vals[idx] else: 0'u32
    bp128_pack_simd(addr buf[0], addr result[blk * 4 * eb], cint(eb))

proc unpackExceptionPage(packed: seq[uint32], count: int, eb: int): seq[uint32] =
  if count == 0:
    return @[]
  if eb <= 0:
    return newSeq[uint32](count)
  let numBlocks = (count + BlockSize - 1) div BlockSize
  result = newSeq[uint32](count)
  var buf: array[BlockSize, uint32]
  for blk in 0 ..< numBlocks:
    bp128_unpack_simd(addr packed[blk * 4 * eb], addr buf[0], cint(eb))
    let rem = min(BlockSize, count - blk * BlockSize)
    for i in 0 ..< rem:
      result[blk * BlockSize + i] = buf[i]

proc encodeFastPfor*(input: seq[uint32], useDelta: bool): FastPforStream =
  result.elemCount = input.len
  result.useDelta = useDelta
  if input.len == 0:
    return

  var work = newSeq[uint32](input.len)
  if useDelta:
    bp128_delta_simd(addr input[0], addr work[0], cint(input.len), 0'u32)
  else:
    for i in 0 ..< input.len:
      work[i] = input[i]

  let fullBlocks = input.len div BlockSize
  result.metas = newSeq[BlockMeta](fullBlocks)

  var blkBuf: array[BlockSize, uint32]
  var lowBuf: array[BlockSize, uint32]

  for bIdx in 0 ..< fullBlocks:
    let base = bIdx * BlockSize
    for i in 0 ..< BlockSize:
      blkBuf[i] = work[base + i]

    let (baseB, maxB, excCnt) = chooseBestBaseBit(blkBuf)
    result.metas[bIdx] = BlockMeta(
      baseBit: uint8(baseB),
      maxBit: uint8(maxB),
      excCount: uint8(excCnt)
    )

    let lowMask = if baseB == 32: 0xFFFFFFFF'u32
                  elif baseB == 0: 0'u32
                  else: (1'u32 shl baseB) - 1'u32
    let eb = maxB - baseB

    for i in 0 ..< BlockSize:
      let v = blkBuf[i]
      lowBuf[i] = v and lowMask
      if eb > 0 and (v shr baseB) != 0'u32:
        result.excPositions.add(uint8(i))
        result.excPages[eb].add(v shr baseB)

    if baseB > 0:
      let oldLen = result.packedWords.len
      result.packedWords.setLen(oldLen + 4 * baseB)
      bp128_pack_simd(addr lowBuf[0], addr result.packedWords[oldLen], cint(baseB))

  # Pack each non-empty exception page using BP128 SIMD
  for eb in 1 .. 32:
    result.excPageLens[eb] = result.excPages[eb].len
    if result.excPages[eb].len > 0:
      result.excPacked[eb] = packExceptionPage(result.excPages[eb], eb)

  let tailStart = fullBlocks * BlockSize
  if tailStart < input.len:
    result.tailValues = work[tailStart ..< input.len]

proc decodeFastPfor*(stream: FastPforStream): seq[uint32] =
  if stream.elemCount == 0:
    return @[]

  var unpackedExc: array[33, seq[uint32]]
  var excCursors: array[33, int]
  for eb in 1 .. 32:
    if stream.excPageLens[eb] > 0:
      unpackedExc[eb] = unpackExceptionPage(stream.excPacked[eb], stream.excPageLens[eb], eb)

  var work = newSeq[uint32](stream.elemCount)
  var lowBuf: array[BlockSize, uint32]
  var wordCursor = 0
  var posCursor = 0

  for bIdx in 0 ..< stream.metas.len:
    let m = stream.metas[bIdx]
    let baseB = int(m.baseBit)
    let maxB = int(m.maxBit)
    let excCnt = int(m.excCount)
    let eb = maxB - baseB

    if baseB > 0:
      bp128_unpack_simd(addr stream.packedWords[wordCursor], addr lowBuf[0], cint(baseB))
      wordCursor += 4 * baseB
    else:
      for i in 0 ..< BlockSize:
        lowBuf[i] = 0'u32

    for _ in 0 ..< excCnt:
      let pos = int(stream.excPositions[posCursor])
      inc posCursor
      let hi = unpackedExc[eb][excCursors[eb]]
      inc excCursors[eb]
      lowBuf[pos] = lowBuf[pos] or (hi shl baseB)

    let base = bIdx * BlockSize
    for i in 0 ..< BlockSize:
      work[base + i] = lowBuf[i]

  let tailStart = stream.metas.len * BlockSize
  for i in 0 ..< stream.tailValues.len:
    work[tailStart + i] = stream.tailValues[i]

  if stream.useDelta:
    result = newSeq[uint32](stream.elemCount)
    bp128_prefix_sum_simd(addr work[0], addr result[0], cint(stream.elemCount), 0'u32)
  else:
    result = work
