import obu
import cdf_codec

proc glorp_heap_reset() {.importc, cdecl.}
proc glorp_malloc(sz: csize_t): pointer {.importc, cdecl.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc avif_verify_symbols_tail(a: ptr uint8, b: ptr uint8, len: uint32): uint64 {.importc, cdecl.}

const
  NUM_CTXS = 6
  SYMBOLS_PER_TILE = 2048
  NUM_TILES = 8

let CTX_ARITIES: array[NUM_CTXS, int32] = [4'i32, 8'i32, 13'i32, 16'i32, 5'i32, 2'i32]

proc splitmix64(st: var uint64): uint64 =
  st += 0x9e3779b97f4a7c15'u64
  var z = st
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  return z xor (z shr 31)

proc genTileSymbols(syms: ptr UncheckedArray[uint8], ctxIds: ptr UncheckedArray[uint8], seed: uint64) =
  var rng = seed
  for i in 0 ..< SYMBOLS_PER_TILE:
    let r = splitmix64(rng)
    let ctx = int32((r + uint64(i * 3)) mod uint64(NUM_CTXS))
    let arity = CTX_ARITIES[ctx]
    # Skewed non-uniform distribution so adaptive CDFs actually converge!
    let raw = uint32((r shr 8) and 255'u64)
    let skewed = if raw < 120'u32: 0'i32
                 elif raw < 185'u32: (1'i32 mod arity)
                 elif raw < 225'u32: (2'i32 mod arity)
                 else: int32((raw xor uint32(i)) mod uint32(arity))
    ctxIds[i] = uint8(ctx)
    syms[i] = uint8(skewed)

proc benchmark*(): uint32 {.exportc, cdecl.} =
  glorp_heap_reset()

  let obuStream = cast[ptr UncheckedArray[uint8]](glorp_malloc(131072))
  let tilePayload = cast[ptr UncheckedArray[uint8]](glorp_malloc(16384))
  let origSyms = cast[ptr UncheckedArray[uint8]](glorp_malloc(SYMBOLS_PER_TILE))
  let ctxIds = cast[ptr UncheckedArray[uint8]](glorp_malloc(SYMBOLS_PER_TILE))
  let decSyms = cast[ptr UncheckedArray[uint8]](glorp_malloc(SYMBOLS_PER_TILE))

  var acc = 0x243f6a8885a308d3'u64

  # Build an AVIF OBU bitstream: Temporal Delimiter + Sequence Header + Frame Header + Tile Groups
  var wPos = 0'i32
  writeObuHeader(obuStream, wPos, OBU_TEMPORAL_DELIMITER, 0'u32)

  # 12-byte Sequence Header payload
  var seqHdr: array[12, uint8]
  seqHdr[0] = 0x00'u8 # seq_profile=0, still_picture=0
  seqHdr[1] = 0x28'u8 # 1080p metadata marker
  writeObuHeader(obuStream, wPos, OBU_SEQUENCE_HEADER, 12'u32)
  for k in 0 ..< 12:
    obuStream[wPos] = seqHdr[k]
    inc wPos

  # Encode NUM_TILES tile groups as OBU_TILE_GROUP packets
  for t in 0 ..< NUM_TILES:
    genTileSymbols(origSyms, ctxIds, 0x9e3779b97f4a7c15'u64 xor (uint64(t) * 0xbf58476d1ce4e5b9'u64))

    var encCdfs: array[NUM_CTXS, CdfModel]
    for c in 0 ..< NUM_CTXS:
      encCdfs[c] = initCdf(CTX_ARITIES[c])

    var enc = initEncoder(tilePayload, 16384)
    for i in 0 ..< SYMBOLS_PER_TILE:
      let c = int32(ctxIds[i])
      enc.encodeSymbol(encCdfs[c], int32(origSyms[i]))
    let encLen = enc.finishEncoder()

    writeObuHeader(obuStream, wPos, OBU_TILE_GROUP, uint32(encLen))
    for b in 0 ..< encLen:
      obuStream[wPos] = tilePayload[b]
      inc wPos

  # Parse OBU bitstream back and roundtrip-decode every tile group
  var rPos = 0'i32
  var tileIdx = 0'i32
  while rPos < wPos:
    let pkt = parseObuHeader(obuStream, rPos, wPos)
    if pkt.obuType == OBU_TILE_GROUP:
      genTileSymbols(origSyms, ctxIds, 0x9e3779b97f4a7c15'u64 xor (uint64(tileIdx) * 0xbf58476d1ce4e5b9'u64))

      var decCdfs: array[NUM_CTXS, CdfModel]
      for c in 0 ..< NUM_CTXS:
        decCdfs[c] = initCdf(CTX_ARITIES[c])

      let slicePtr = cast[ptr UncheckedArray[uint8]](addr obuStream[pkt.payloadOffset])
      var dec = initDecoder(slicePtr, pkt.payloadSize)
      for i in 0 ..< SYMBOLS_PER_TILE:
        let c = int32(ctxIds[i])
        decSyms[i] = uint8(dec.decodeSymbol(decCdfs[c]))

      let tailHash = avif_verify_symbols_tail(addr origSyms[0], addr decSyms[0], uint32(SYMBOLS_PER_TILE))
      if (tailHash shr 32) == 0xBAD00000'u64:
        return uint32(tailHash and 0xffffffff'u64)

      let tileHash = XXH64(addr obuStream[pkt.payloadOffset], csize_t(pkt.payloadSize), acc xor tailHash)
      acc = acc xor tileHash
      inc tileIdx

  let obuHash = XXH64(addr obuStream[0], csize_t(wPos), acc xor uint64(tileIdx))
  return uint32((obuHash xor (obuHash shr 32)) and 0xffffffff'u64)
