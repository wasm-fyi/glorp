{.push checks: off.}

import vlq, sourcemap

var
  gMapBuf: array[32768, uint8]
  gTable: SourceMapTable

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc setAscii(dst: ptr UncheckedArray[uint8], s: cstring): int32 =
  var i: int32 = 0
  while s[i] != '\0':
    dst[i] = uint8(s[i])
    inc i
  i

proc verifyGoldenSourceMap(): uint64 =
  var h = 14695981039346656037'u64
  let p = cast[ptr UncheckedArray[uint8]](addr gMapBuf[0])

  # 1. Verify individual Base64-VLQ decodings: "A"->0, "C"->1, "D"->-1, "gB"->16, "hB"->-16
  let n1 = setAscii(p, "ACDgBhB")
  var pos: int32 = 0
  var v: int32 = 0
  if not decodeVlq(p, pos, n1, v) or v != 0: return 0
  if not decodeVlq(p, pos, n1, v) or v != 1: return 0
  if not decodeVlq(p, pos, n1, v) or v != -1: return 0
  if not decodeVlq(p, pos, n1, v) or v != 16: return 0
  if not decodeVlq(p, pos, n1, v) or v != -16: return 0
  if pos != n1: return 0

  # 2. Verify full SourceMap v3 string with 4-field, 5-field, 1-field unmapped, and ';' line resets:
  # Line 0: "AAAA,QAAM,KACDA;IAAMA"
  #   seg0: [0,0,0,0] -> (0,0) -> (file=0, line=0, col=0, name=-1)
  #   seg1: [+8,0,0,+6] -> (0,8) -> (file=0, line=0, col=6, name=-1)
  #   seg2: [+5,0,+1,-1,+0] -> (0,13) -> (file=0, line=1, col=5, name=0)
  #   line 1: genCol resets to 0; "+4, 0, 0, +6, +0" -> (1,4) -> (file=0, line=1, col=11, name=0)
  let n2 = setAscii(p, "AAAA,QAAM,KACDA;IAAMA")
  if not parseMappings(p, n2, gTable): return 0
  if gTable.count != 4 or gTable.lineCount != 2: return 0

  let idx0 = resolveOffset(gTable, 0, 0)
  let idx1 = resolveOffset(gTable, 0, 10) # falls back to seg1 at col=8
  let idx2 = resolveOffset(gTable, 0, 13)
  let idx3 = resolveOffset(gTable, 1, 100)
  if idx0 != 0 or idx1 != 1 or idx2 != 2 or idx3 != 3: return 0
  if gTable.entries[idx1].srcCol != 6: return 0
  if gTable.entries[idx2].srcLine != 1 or gTable.entries[idx2].srcCol != 5 or gTable.entries[idx2].nameIdx != 0: return 0
  if gTable.entries[idx3].srcCol != 11: return 0

  h = fnv64(h, uint64(gTable.entries[idx1].srcCol))
  h = fnv64(h, uint64(gTable.entries[idx2].srcLine))
  h = fnv64(h, uint64(gTable.entries[idx3].srcCol))
  h

proc synthesizeSourceMap(rng: var uint64, numLines, segsPerLine: int32): int32 =
  let p = cast[ptr UncheckedArray[uint8]](addr gMapBuf[0])
  let cap = int32(len(gMapBuf))
  var pos: int32 = 0

  var curFile: int32 = 0
  var curLine: int32 = 0
  var curCol: int32 = 0
  var curName: int32 = 0

  for ln in 0 ..< numLines:
    if ln > 0:
      if pos >= cap: return -1
      p[pos] = uint8(';')
      inc pos
    var genCol: int32 = 0
    for s in 0 ..< segsPerLine:
      if s > 0:
        if pos >= cap: return -1
        p[pos] = uint8(',')
        inc pos

      let dGen = 2 + int32(splitmix64(rng) mod 24'u64)
      genCol += dGen
      if not encodeVlq(dGen, p, pos, cap): return -1

      # 1-in-12 unmapped 1-field segment
      if (splitmix64(rng) mod 12'u64) == 0'u64:
        continue

      let nextFile = int32(splitmix64(rng) mod 8'u64)
      let nextLine = curLine + int32((splitmix64(rng) mod 9'u64)) - 2
      let safeLine = if nextLine < 0: 0 else: nextLine
      let nextCol = int32(splitmix64(rng) mod 80'u64)

      if not encodeVlq(nextFile - curFile, p, pos, cap): return -1
      if not encodeVlq(safeLine - curLine, p, pos, cap): return -1
      if not encodeVlq(nextCol - curCol, p, pos, cap): return -1

      curFile = nextFile
      curLine = safeLine
      curCol = nextCol

      if (splitmix64(rng) and 1'u64) == 0'u64:
        let nextName = int32(splitmix64(rng) mod 64'u64)
        if not encodeVlq(nextName - curName, p, pos, cap): return -1
        curName = nextName

  pos

proc benchmark*(): uint64 {.exportc.} =
  var h = verifyGoldenSourceMap()
  if h == 0'u64:
    return 0xDEAD0001'u64

  var rng = 0x13572468ace0bdf1'u64
  let p = cast[ptr UncheckedArray[uint8]](addr gMapBuf[0])

  for round in 0 ..< 24:
    # Wasm SourceMaps typically put all code offsets on line 0, plus multi-line stress
    let lines = if (round and 1) == 0: 1'i32 else: 8'i32
    let segs = if lines == 1: 360'i32 else: 48'i32
    let mapLen = synthesizeSourceMap(rng, lines, segs)
    if mapLen <= 0:
      return 0xDEAD0002'u64

    if not parseMappings(p, mapLen, gTable):
      return 0xDEAD0003'u64

    h = fnv64(h, uint64(mapLen))
    h = fnv64(h, uint64(gTable.count))
    h = fnv64(h, uint64(gTable.unmappedCount))

    # Resolve 128 compiled Wasm offsets via binary search
    let maxCol = gTable.entries[gTable.count - 1].genCol + 16
    for q in 0 ..< 128:
      let qLine = int32(splitmix64(rng) mod uint64(gTable.lineCount))
      let qCol = int32(splitmix64(rng) mod uint64(maxCol))
      let idx = resolveOffset(gTable, qLine, qCol)
      if idx >= 0:
        let e = gTable.entries[idx]
        h = fnv64(h, uint64(uint32(e.srcFile)) or (uint64(uint32(e.srcLine)) shl 16))
        h = fnv64(h, uint64(uint32(e.srcCol)) or (uint64(uint32(e.nameIdx)) shl 32))
      else:
        h = fnv64(h, 0xffffffffffffffff'u64)

  h
