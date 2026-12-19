import std/math
import block_allocator

proc paXxh64*(data: pointer, length: csize_t, seed: uint64): uint64 {.importc: "pa_xxh64", cdecl.}

type
  SequenceState* = object
    seqId*: int32
    tokens*: seq[int32]
    blockTable*: seq[int32]
    lastQuery*: seq[float32]

proc hashBlockPrefix*(parentHash: uint64, tokSlice: openArray[int32]): uint64 =
  paXxh64(unsafeAddr tokSlice[0], csize_t(tokSlice.len * sizeof(int32)), parentHash xor 0x9E3779B97F4A7C15'u64)

proc writeKvToken*(pool: var BlockPool, physBlk, slotInBlk, tokenId, pos: int32) =
  let blkBase = int(physBlk) * int(BlockFloats)
  let headStride = int(BlockSize * HeadDim)
  for h in 0 ..< int(NumKVHeads):
    let dstOff = blkBase + h * headStride + int(slotInBlk) * int(HeadDim)
    let phase = float32(tokenId mod 97) * 0.07f + float32(pos) * 0.03f + float32(h) * 0.41f
    for d in 0 ..< int(HeadDim):
      let ang = phase + float32(d) * 0.19f
      pool.kPool[dstOff + d] = 0.65'f32 * cos(ang) + 0.15'f32 * float32(((tokenId + d) and 7) - 3)
      pool.vPool[dstOff + d] = 0.55'f32 * sin(ang * 1.13f) + 0.12'f32 * float32(((pos + d) and 5) - 2)

proc createPrefillSequence*(pool: var BlockPool, seqId: int32, promptTokens: seq[int32]): SequenceState =
  result.seqId = seqId
  result.tokens = promptTokens
  result.blockTable = @[]
  result.lastQuery = newSeq[float32](int(NumQHeads * HeadDim))

  var curHash = 0x123456789ABCDEF0'u64
  var pos = 0'i32
  let nTok = int32(promptTokens.len)

  while pos < nTok:
    let chunkLen = min(BlockSize, nTok - pos)
    if chunkLen == BlockSize:
      curHash = hashBlockPrefix(curHash, promptTokens[int(pos) ..< int(pos + BlockSize)])
      let hitBlk = pool.lookupPrefix(curHash)
      if hitBlk >= 0'i32:
        pool.incRef(hitBlk)
        pool.prefixHits += 1
        result.blockTable.add(hitBlk)
        pos += BlockSize
        continue

    let blk = pool.allocBlock()
    for s in 0 ..< chunkLen:
      pool.writeKvToken(blk, s, promptTokens[int(pos + s)], pos + s)
    if chunkLen == BlockSize:
      pool.insertPrefix(curHash, blk)
    result.blockTable.add(blk)
    pos += chunkLen

proc forkSequence*(pool: var BlockPool, parent: SequenceState, childSeqId: int32): SequenceState =
  result.seqId = childSeqId
  result.tokens = parent.tokens
  result.blockTable = parent.blockTable
  result.lastQuery = parent.lastQuery
  for blk in result.blockTable:
    pool.incRef(blk)

proc appendDecodedToken*(pool: var BlockPool, s: var SequenceState, newTok: int32) =
  let pos = int32(s.tokens.len)
  let slot = pos mod BlockSize
  s.tokens.add(newTok)

  if slot == 0'i32:
    let blk = pool.allocBlock()
    pool.writeKvToken(blk, 0'i32, newTok, pos)
    s.blockTable.add(blk)
  else:
    let lastIdx = s.blockTable.len - 1
    let phys = pool.ensureWritableBlock(s.blockTable[lastIdx])
    s.blockTable[lastIdx] = phys
    pool.writeKvToken(phys, slot, newTok, pos)

proc freeSequence*(pool: var BlockPool, s: var SequenceState) =
  for blk in s.blockTable:
    pool.decRef(blk)
  s.blockTable.setLen(0)
