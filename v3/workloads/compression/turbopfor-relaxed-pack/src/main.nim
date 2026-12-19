import turbopfor

proc glorp_heap_reset() {.importc, cdecl.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc wasmTrap() {.importc: "__builtin_trap", nodecl, noreturn.}

const
  NUM_BLOCKS = 120

var
  gSrc: array[BLOCK_LEN, uint32]
  gDec: array[BLOCK_LEN, uint32]
  gEncoded: array[BLOCK_LEN * 10, uint8]
  gScratch: array[BLOCK_LEN, uint32]

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc fillBlock(blkIdx: int, rng: var uint64) =
  let kind = blkIdx mod 6
  if kind == 0 or kind == 1:
    # All-zero sparse empty blocks (triggers branch-hinted fast path)
    pfor_zero_block(addr gSrc[0], uint32(BLOCK_LEN))
  elif kind == 2:
    # Constant nonzero block
    let c = uint32((splitmix64(rng) and 0xffff'u64) + 100'u64)
    for i in 0 ..< BLOCK_LEN:
      gSrc[i] = c
  elif kind == 3:
    # Small 5-bit deltas + 4 outliers (PFOR exception patching!)
    let base = uint32(100000 + blkIdx * 37)
    for i in 0 ..< BLOCK_LEN:
      let r = uint32(splitmix64(rng) and 31'u64)
      gSrc[i] = base + r
    gSrc[17] = base + 0x12345'u32
    gSrc[43] = base + 0x765432'u32
    gSrc[88] = base + 0x00ffff'u32
    gSrc[119] = base + 0x9abcdef'u32
  elif kind == 4:
    # Uniform 13-bit clustered values
    let base = uint32(blkIdx * 997)
    for i in 0 ..< BLOCK_LEN:
      gSrc[i] = base + uint32(splitmix64(rng) and 8191'u64)
  else:
    # High-entropy 27-bit + full-32-bit blocks
    let shift = if (blkIdx and 1) == 0: 27 else: 32
    let mask = if shift == 32: 0xffffffff'u32 else: (1'u32 shl 27) - 1'u32
    for i in 0 ..< BLOCK_LEN:
      gSrc[i] = uint32(splitmix64(rng)) and mask

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var rng = 0x243f6a8885a308d3'u64
  var h = 0x9e3779b97f4a7c15'u64

  for b in 0 ..< NUM_BLOCKS:
    fillBlock(b, rng)
    pfor_copy_block(addr gScratch[0], addr gSrc[0], uint32(BLOCK_LEN))

    let encLen = turbopforEncode128(addr gScratch[0], addr gEncoded[0])
    let decLen = turbopforDecode128(addr gEncoded[0], addr gDec[0])

    if encLen != decLen:
      wasmTrap()
    for i in 0 ..< BLOCK_LEN:
      if gDec[i] != gSrc[i]:
        wasmTrap()

    h = XXH64(addr gEncoded[0], csize_t(encLen), h xor uint64(encLen))
  h
