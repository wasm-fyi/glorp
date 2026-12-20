import bitpack

const
  MAX_ELEMS* = 4096
  MAX_FRAMES* = MAX_ELEMS div FRAME_LEN

type
  FrameMeta* = object
    minBase*: uint32
    wordOffset*: uint32
    bitWidth*: uint8

  ForArchive* = object
    frames*: array[MAX_FRAMES, FrameMeta]
    frameCount*: uint32
    elemCount*: uint32
    writer*: BitWriter

proc encodeFor*(arch: var ForArchive, input: openArray[uint32], n: uint32) =
  arch.frameCount = 0'u32
  arch.elemCount = n
  initBitWriter(arch.writer)

  var frameBuf: array[FRAME_LEN, uint32]
  var idx = 0'u32
  while idx < n:
    let remaining = n - idx
    let count = if remaining >= uint32(FRAME_LEN): uint32(FRAME_LEN) else: remaining

    var minVal = input[idx]
    var maxVal = input[idx]
    for j in 0'u32 ..< count:
      let v = input[idx + j]
      frameBuf[j] = v
      if v < minVal: minVal = v
      if v > maxVal: maxVal = v

    let span = maxVal - minVal
    let bw = bitWidth32(span)

    let fIdx = arch.frameCount
    arch.frames[fIdx].minBase = minVal
    arch.frames[fIdx].bitWidth = bw
    arch.frames[fIdx].wordOffset = arch.writer.wordCount
    inc arch.frameCount

    for j in 0'u32 ..< count:
      let delta = frameBuf[j] - minVal
      writeBits(arch.writer, delta, bw)
    alignToWord(arch.writer)

    idx += count

proc decodeFor*(arch: var ForArchive, output: var openArray[uint32]) =
  var outIdx = 0'u32
  for fIdx in 0'u32 ..< arch.frameCount:
    let meta = arch.frames[fIdx]
    let remaining = arch.elemCount - outIdx
    let count = if remaining >= uint32(FRAME_LEN): uint32(FRAME_LEN) else: remaining
    let base = meta.minBase
    let bw = meta.bitWidth
    let wOff = meta.wordOffset

    if bw == 0'u8:
      for j in 0'u32 ..< count:
        output[outIdx + j] = base
    else:
      var accum = 0'u64
      var bitsAvail = 0'u32
      var wPos = wOff
      let mask =
        if bw == 32'u8: 0xFFFF_FFFF'u64
        else: (1'u64 shl bw) - 1'u64
      for j in 0'u32 ..< count:
        while bitsAvail < uint32(bw):
          accum = accum or (uint64(arch.writer.words[wPos]) shl bitsAvail)
          inc wPos
          bitsAvail += 32'u32
        let delta = uint32(accum and mask)
        accum = accum shr bw
        bitsAvail -= uint32(bw)
        output[outIdx + j] = base + delta

    outIdx += count

proc randomAccessFor*(arch: ForArchive, globalIdx: uint32): uint32 =
  let fIdx = globalIdx div uint32(FRAME_LEN)
  let elemIdx = globalIdx mod uint32(FRAME_LEN)
  let meta = arch.frames[fIdx]
  let delta = readBitsAt(arch.writer.words, meta.wordOffset, elemIdx, meta.bitWidth)
  result = meta.minBase + delta
