const
  BlockSize* = 16'i32
  NumKVHeads* = 4'i32
  NumQHeads* = 8'i32
  HeadDim* = 32'i32
  NumPhysBlocks* = 192'i32
  BlockFloats* = NumKVHeads * BlockSize * HeadDim

proc paCopyBlock*(dst, src: ptr float32, numFloats: int32) {.importc: "pa_copy_block", cdecl.}

type
  PrefixEntry* = object
    hashKey*: uint64
    physBlock*: int32
    valid*: bool

  BlockPool* = object
    kPool*: seq[float32]
    vPool*: seq[float32]
    refCount*: seq[int32]
    blockHash*: seq[uint64]
    hasHash*: seq[bool]
    freeStack*: seq[int32]
    prefixTable*: seq[PrefixEntry]
    cowCopies*: int64
    prefixHits*: int64
    allocCount*: int64

const PrefixCap = 512

proc initBlockPool*(): BlockPool =
  result.kPool = newSeq[float32](int(NumPhysBlocks * BlockFloats))
  result.vPool = newSeq[float32](int(NumPhysBlocks * BlockFloats))
  result.refCount = newSeq[int32](int(NumPhysBlocks))
  result.blockHash = newSeq[uint64](int(NumPhysBlocks))
  result.hasHash = newSeq[bool](int(NumPhysBlocks))
  result.freeStack = newSeq[int32](int(NumPhysBlocks))
  result.prefixTable = newSeq[PrefixEntry](PrefixCap)
  for i in 0 ..< int(NumPhysBlocks):
    result.freeStack[i] = NumPhysBlocks - 1'i32 - int32(i)

proc lookupPrefix*(pool: BlockPool, hashKey: uint64): int32 =
  var idx = int(hashKey and uint64(PrefixCap - 1))
  for probe in 0 ..< PrefixCap:
    let e = pool.prefixTable[idx]
    if not e.valid:
      return -1'i32
    if e.hashKey == hashKey:
      return e.physBlock
    idx = (idx + 1) and (PrefixCap - 1)
  -1'i32

proc insertPrefix*(pool: var BlockPool, hashKey: uint64, physBlock: int32) =
  var idx = int(hashKey and uint64(PrefixCap - 1))
  for probe in 0 ..< PrefixCap:
    if not pool.prefixTable[idx].valid or pool.prefixTable[idx].hashKey == hashKey:
      pool.prefixTable[idx] = PrefixEntry(hashKey: hashKey, physBlock: physBlock, valid: true)
      pool.blockHash[physBlock] = hashKey
      pool.hasHash[physBlock] = true
      return
    idx = (idx + 1) and (PrefixCap - 1)

proc removePrefix*(pool: var BlockPool, hashKey: uint64, physBlock: int32) =
  var idx = int(hashKey and uint64(PrefixCap - 1))
  for probe in 0 ..< PrefixCap:
    if not pool.prefixTable[idx].valid:
      return
    if pool.prefixTable[idx].hashKey == hashKey and pool.prefixTable[idx].physBlock == physBlock:
      pool.prefixTable[idx].valid = false
      return
    idx = (idx + 1) and (PrefixCap - 1)

proc allocBlock*(pool: var BlockPool): int32 =
  if pool.freeStack.len == 0:
    return -1'i32
  let blk = pool.freeStack.pop()
  pool.refCount[blk] = 1'i32
  pool.hasHash[blk] = false
  pool.blockHash[blk] = 0'u64
  pool.allocCount += 1
  blk

proc incRef*(pool: var BlockPool, physBlock: int32) =
  pool.refCount[physBlock] += 1'i32

proc decRef*(pool: var BlockPool, physBlock: int32) =
  pool.refCount[physBlock] -= 1'i32
  if pool.refCount[physBlock] == 0'i32:
    if pool.hasHash[physBlock]:
      pool.removePrefix(pool.blockHash[physBlock], physBlock)
      pool.hasHash[physBlock] = false
    pool.freeStack.add(physBlock)

proc ensureWritableBlock*(pool: var BlockPool, physBlock: int32): int32 =
  if pool.refCount[physBlock] == 1'i32:
    if pool.hasHash[physBlock]:
      pool.removePrefix(pool.blockHash[physBlock], physBlock)
      pool.hasHash[physBlock] = false
    return physBlock
  # Copy-on-Write (CoW) split into a fresh physical block
  let newBlk = pool.allocBlock()
  if newBlk < 0:
    return physBlock
  let oldOff = int(physBlock) * int(BlockFloats)
  let newOff = int(newBlk) * int(BlockFloats)
  paCopyBlock(unsafeAddr pool.kPool[newOff], unsafeAddr pool.kPool[oldOff], BlockFloats)
  paCopyBlock(unsafeAddr pool.vPool[newOff], unsafeAddr pool.vPool[oldOff], BlockFloats)
  pool.decRef(physBlock)
  pool.cowCopies += 1
  newBlk
