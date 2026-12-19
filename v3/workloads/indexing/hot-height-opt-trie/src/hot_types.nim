proc glorp_heap_reset*() {.importc, cdecl.}
proc glorp_malloc*(size: csize_t): pointer {.importc, cdecl.}
proc glorp_calloc*(nmemb: csize_t, size: csize_t): pointer {.importc, cdecl.}
proc glorp_free*(p: pointer) {.importc, cdecl.}
proc xxh64*(input: pointer, length: csize_t, seed: uint64): uint64 {.importc: "XXH64", cdecl.}

proc hot_extract_bits_c*(key: ptr uint8, keyLen: uint32, discBits: ptr uint16, numBits: uint32): uint32 {.importc, cdecl.}
proc hot_simd_match_child*(queryMask: uint32, prefixMasks: ptr uint32, prefixBits: ptr uint32, numEntries: uint32): int32 {.importc, cdecl.}
proc hot_descend_tail*(nodes: pointer, curTagged: uint32, key: ptr uint8, keyLen: uint32): uint32 {.importc, cdecl.}

const
  HOT_MAX_FANOUT* = 32
  HOT_MAX_BITS* = 32

type
  HotNode* = object
    numEntries*: uint8
    numDiscBits*: uint8
    minBitPos*: uint16
    maxBitPos*: uint16
    pad*: uint16
    discBits*: array[32, uint16]
    prefixMasks*: array[32, uint32]
    prefixBits*: array[32, uint32]
    children*: array[32, uint32]

  HotLeaf* = object
    keyOff*: uint32
    keyLen*: uint16
    pad*: uint16
    val*: uint64

  HotTree* = object
    nodes*: ptr UncheckedArray[HotNode]
    numNodes*: uint32
    capNodes*: uint32
    leaves*: ptr UncheckedArray[HotLeaf]
    numLeaves*: uint32
    capLeaves*: uint32
    keyArena*: ptr UncheckedArray[uint8]
    arenaUsed*: uint32
    arenaCap*: uint32
    root*: uint32
    splits*: uint32

template tagLeaf*(lid: uint32): uint32 = (lid shl 1) or 1'u32
template tagNode*(nid: uint32): uint32 = (nid shl 1)
template isLeafTag*(tag: uint32): bool = (tag and 1'u32) != 0'u32
template untagId*(tag: uint32): uint32 = tag shr 1
