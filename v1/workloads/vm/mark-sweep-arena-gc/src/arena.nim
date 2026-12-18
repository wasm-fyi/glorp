{.push checks: off.}

const
  NUM_CLASSES* = 8'u32
  SLAB_BYTES*  = 4096'u32
  NUM_SLABS*   = 96'u32
  ARENA_BASE*  = 64'u32
  ARENA_BYTES* = ARENA_BASE + NUM_SLABS * SLAB_BYTES

  ALLOC_MAGIC* = 0x4743424B'u32
  FREE_MAGIC*  = 0x46524545'u32

  CLR_WHITE*   = 0'u32
  CLR_GRAY*    = 1'u32
  CLR_BLACK*   = 2'u32

  OK_INT*      = 0'u32
  OK_PAIR*     = 1'u32
  OK_TUPLE*    = 2'u32
  OK_ARRAY*    = 3'u32
  OK_CLOSURE*  = 4'u32

  VAL_NIL*     = 0'u32

const CLASS_SIZES*: array[8, uint32] = [24'u32, 32'u32, 48'u32, 64'u32, 96'u32, 128'u32, 192'u32, 256'u32]

type
  Arena* = object
    mem*: array[ARENA_BYTES, uint8]
    slabClass*: array[NUM_SLABS, uint8]
    slabUsed*: array[NUM_SLABS, uint8]
    numSlabs*: uint32
    freeHead*: array[NUM_CLASSES, uint32]
    nextObjId*: uint32
    totalAllocs*: uint64
    totalBytesAlloc*: uint64

proc makeIntVal*(v: int32): uint32 {.inline.} =
  (cast[uint32](v) shl 1) or 1'u32

proc isIntVal*(v: uint32): bool {.inline.} =
  (v and 1'u32) != 0'u32

proc getIntVal*(v: uint32): int32 {.inline.} =
  cast[int32](v) shr 1

proc isPtrVal*(v: uint32): bool {.inline.} =
  v >= ARENA_BASE and (v and 1'u32) == 0'u32

proc readU32*(a: Arena, off: uint32): uint32 {.inline.} =
  uint32(a.mem[off]) or
  (uint32(a.mem[off + 1'u32]) shl 8) or
  (uint32(a.mem[off + 2'u32]) shl 16) or
  (uint32(a.mem[off + 3'u32]) shl 24)

proc writeU32*(a: var Arena, off: uint32, v: uint32) {.inline.} =
  a.mem[off] = uint8(v and 0xFF'u32)
  a.mem[off + 1'u32] = uint8((v shr 8) and 0xFF'u32)
  a.mem[off + 2'u32] = uint8((v shr 16) and 0xFF'u32)
  a.mem[off + 3'u32] = uint8((v shr 24) and 0xFF'u32)

proc getMagic*(a: Arena, blk: uint32): uint32 {.inline.} = a.readU32(blk)
proc setMagic*(a: var Arena, blk: uint32, m: uint32) {.inline.} = a.writeU32(blk, m)

proc getSizeClass*(a: Arena, blk: uint32): uint32 {.inline.} = a.readU32(blk + 4'u32) and 0xFF'u32
proc getColor*(a: Arena, blk: uint32): uint32 {.inline.} = (a.readU32(blk + 4'u32) shr 8) and 0xFF'u32
proc getKind*(a: Arena, blk: uint32): uint32 {.inline.} = (a.readU32(blk + 4'u32) shr 16) and 0xFF'u32
proc getNumSlots*(a: Arena, blk: uint32): uint32 {.inline.} = (a.readU32(blk + 4'u32) shr 24) and 0xFF'u32

proc setMeta*(a: var Arena, blk: uint32, sc, clr, kind, nslots: uint32) {.inline.} =
  a.writeU32(blk + 4'u32, (sc and 0xFF'u32) or ((clr and 0xFF'u32) shl 8) or ((kind and 0xFF'u32) shl 16) or ((nslots and 0xFF'u32) shl 24))

proc setColor*(a: var Arena, blk: uint32, clr: uint32) {.inline.} =
  let m = a.readU32(blk + 4'u32) and (not 0x0000FF00'u32)
  a.writeU32(blk + 4'u32, m or ((clr and 0xFF'u32) shl 8))

proc getNextFree*(a: Arena, blk: uint32): uint32 {.inline.} = a.readU32(blk + 8'u32)
proc setNextFree*(a: var Arena, blk: uint32, v: uint32) {.inline.} = a.writeU32(blk + 8'u32, v)

proc getAux*(a: Arena, blk: uint32): uint32 {.inline.} = a.readU32(blk + 12'u32)
proc setAux*(a: var Arena, blk: uint32, v: uint32) {.inline.} = a.writeU32(blk + 12'u32, v)

proc getSlot*(a: Arena, blk: uint32, idx: uint32): uint32 {.inline.} =
  a.readU32(blk + 16'u32 + idx * 4'u32)

proc setSlot*(a: var Arena, blk: uint32, idx: uint32, val: uint32) {.inline.} =
  a.writeU32(blk + 16'u32 + idx * 4'u32, val)

proc classForSlots*(numSlots: uint32): uint32 {.inline.} =
  let need = 16'u32 + numSlots * 4'u32
  for i in 0'u32 ..< NUM_CLASSES:
    if CLASS_SIZES[i] >= need:
      return i
  NUM_CLASSES - 1'u32

proc reset*(a: var Arena) =
  a.numSlabs = 0'u32
  a.nextObjId = 1'u32
  a.totalAllocs = 0'u64
  a.totalBytesAlloc = 0'u64
  for i in 0'u32 ..< NUM_CLASSES:
    a.freeHead[i] = 0'u32
  for i in 0'u32 ..< NUM_SLABS:
    a.slabUsed[i] = 0'u8
    a.slabClass[i] = 0'u8

proc carveSlab*(a: var Arena, sc: uint32): bool =
  if a.numSlabs >= NUM_SLABS: return false
  let s = a.numSlabs
  a.numSlabs += 1'u32
  a.slabUsed[s] = 1'u8
  a.slabClass[s] = uint8(sc)
  let bsize = CLASS_SIZES[sc]
  let base = ARENA_BASE + s * SLAB_BYTES
  let count = SLAB_BYTES div bsize
  # Push blocks in reverse order onto freeHead[sc] so allocation pops low-to-high
  var i = count
  while i > 0'u32:
    i -= 1'u32
    let blk = base + i * bsize
    a.setMagic(blk, FREE_MAGIC)
    a.setMeta(blk, sc, CLR_WHITE, 0'u32, 0'u32)
    a.setNextFree(blk, a.freeHead[sc])
    a.freeHead[sc] = blk
  true

proc popFree*(a: var Arena, sc: uint32, kind: uint32, numSlots: uint32, aux: uint32): uint32 =
  let blk = a.freeHead[sc]
  if blk == 0'u32: return 0'u32
  a.freeHead[sc] = a.getNextFree(blk)
  a.setMagic(blk, ALLOC_MAGIC)
  a.setMeta(blk, sc, CLR_WHITE, kind, numSlots)
  a.setNextFree(blk, a.nextObjId)
  a.nextObjId += 1'u32
  a.setAux(blk, aux)
  for i in 0'u32 ..< numSlots:
    a.setSlot(blk, i, VAL_NIL)
  a.totalAllocs += 1'u64
  a.totalBytesAlloc += uint64(CLASS_SIZES[sc])
  blk
