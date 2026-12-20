import sqlite_varint
import sqlite_record

proc glorp_heap_reset() {.importc.}

{.push header: "varint_simd.h".}
proc sqlite_simd_scan_cols(colA: ptr int32; colB: ptr int64; count: int32; minA: int32; outMatches: ptr int32): uint64 {.importc.}
proc sqlite_simd_highbit_mask16(p: ptr uint8): uint32 {.importc.}
proc sqlite_simd_page_digest(buf: ptr uint8; length: int32): uint64 {.importc.}
{.pop.}

const
  ROWS_PER_PAGE = 64
  NUM_PAGES = 3
  PAGE_CAP = 8192

var
  gPageBuf: array[PAGE_CAP, uint8]
  gColA: array[ROWS_PER_PAGE, int32]
  gColB: array[ROWS_PER_PAGE, int64]

proc fnvMix(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc recordsEqual(a, b: ptr Record): bool =
  if a.numCols != b.numCols: return false
  for i in 0 ..< a.numCols:
    let ca = addr a.cols[i]
    let cb = addr b.cols[i]
    if ca.kind != cb.kind: return false
    case ca.kind
    of ckNull: discard
    of ckInt:
      if ca.intVal != cb.intVal: return false
    of ckFloat:
      if cast[uint64](ca.fltVal) != cast[uint64](cb.fltVal): return false
    of ckText, ckBlob:
      if ca.len != cb.len: return false
      for j in 0 ..< ca.len:
        if ca.bytes[j] != cb.bytes[j]: return false
  return true

proc verifyVarintBoundaries(h: var uint64): bool =
  const testVals = [
    0'u64, 1'u64, 127'u64, 128'u64, 16383'u64, 16384'u64,
    2097151'u64, 2097152'u64, 268435455'u64, 0xffffffff'u64,
    0x00ffffffffffffff'u64, 0x0100000000000000'u64, 0xffffffffffffffff'u64
  ]
  var buf: array[16, uint8]
  let p = cast[ptr UncheckedArray[uint8]](addr buf[0])
  for tv in testVals:
    let n = putVarint(p, 0, tv)
    if n != varintLen(tv): return false
    let (dec, n2) = getVarint(p, 0, 16)
    if n != n2 or dec != tv: return false
    h = fnvMix(h, dec)
    h = fnvMix(h, uint64(n))
  return true

proc buildSyntheticRecord(rng: var uint64; idx: int32; rec: var Record) =
  rec.numCols = 6
  let r0 = splitmix64(rng)
  let r1 = splitmix64(rng)

  # Col 0: boundary-spanning signed integers (0, 1, i8, i16, i24, i32, i48, i64)
  rec.cols[0].kind = ckInt
  case (idx and 7)
  of 0: rec.cols[0].intVal = 0
  of 1: rec.cols[0].intVal = 1
  of 2: rec.cols[0].intVal = int64(cast[int8](uint8(r0 and 0xff'u64)))
  of 3: rec.cols[0].intVal = int64(cast[int16](uint16(r0 and 0xffff'u64)))
  of 4: rec.cols[0].intVal = int64(r0 and 0x7fffff'u64) - 4194304
  of 5: rec.cols[0].intVal = int64(cast[int32](uint32(r0 and 0xffffffff'u64)))
  of 6: rec.cols[0].intVal = (cast[int64](r0) shr 16)
  else: rec.cols[0].intVal = cast[int64](r0)

  # Col 1: 32-bit metric for SIMD scan
  rec.cols[1].kind = ckInt
  rec.cols[1].intVal = int64(cast[int32](r1 and 0xffff'u64)) - 16384

  # Col 2: nullable or float
  if (idx mod 5) == 0:
    rec.cols[2].kind = ckNull
  else:
    rec.cols[2].kind = ckFloat
    rec.cols[2].fltVal = float64((r1 shr 16) and 0x3fff'u64) * 0.125 - 500.0

  # Col 3: TEXT
  let tlen = int32(4 + ((r0 shr 8) mod 28))
  rec.cols[3].kind = ckText
  rec.cols[3].len = tlen
  for j in 0 ..< tlen:
    rec.cols[3].bytes[j] = uint8(ord('a') + ((int(r1 and 0x7fffffff'u64) + j * 7) mod 26))

  # Col 4: BLOB
  let blen = int32((r1 shr 32) mod 20)
  rec.cols[4].kind = ckBlob
  rec.cols[4].len = blen
  for j in 0 ..< blen:
    rec.cols[4].bytes[j] = uint8((r0 shr ((j and 7) * 8)) and 0xff'u64) xor uint8(j)

  # Col 5: constant 0/1 or 48-bit timestamp
  rec.cols[5].kind = ckInt
  rec.cols[5].intVal = if (idx and 3) == 0: 1 else: 1735000000000'i64 + int64(idx) * 31337

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  var rng = 0x517E_BEEF_CAFE_0001'u64
  var h = 14695981039346656037'u64

  if not verifyVarintBoundaries(h):
    return 0xDEAD0001'u64

  var rowSeeds: array[ROWS_PER_PAGE, uint64]
  let pBuf = cast[ptr UncheckedArray[uint8]](addr gPageBuf[0])
  discard pBuf

  for page in 0 ..< NUM_PAGES:
    var cellOffsets: array[ROWS_PER_PAGE, int32]
    var cellLens: array[ROWS_PER_PAGE, int32]
    var pos = 0'i32

    var srcRec: Record
    var decRec: Record

    for row in 0 ..< ROWS_PER_PAGE:
      let globalId = int32(page * ROWS_PER_PAGE + row)
      rowSeeds[row] = rng
      buildSyntheticRecord(rng, globalId, srcRec)
      let rowid = uint64(globalId * 137 + 1000)
      let written = encodeTableLeafCell(rowid, addr srcRec, cast[ptr UncheckedArray[uint8]](addr gPageBuf[pos]), PAGE_CAP - pos)
      if written <= 0:
        return 0xDEAD0002'u64
      cellOffsets[row] = pos
      cellLens[row] = written
      pos += written

    # SIMD128 page digest + highbit scan
    h = fnvMix(h, sqlite_simd_page_digest(addr gPageBuf[0], pos))
    if pos >= 16:
      h = fnvMix(h, uint64(sqlite_simd_highbit_mask16(addr gPageBuf[0])))

    # Decode all cells back, verify lossless roundtrip, materialize columnar arrays for SIMD scan
    for row in 0 ..< ROWS_PER_PAGE:
      let globalId = int32(page * ROWS_PER_PAGE + row)
      let expectedRowid = uint64(globalId * 137 + 1000)
      let off = cellOffsets[row]
      let clen = cellLens[row]
      let (decRowid, decLen, ok) = decodeTableLeafCell(cast[ptr UncheckedArray[uint8]](addr gPageBuf[off]), clen, addr decRec)
      if not ok or decRowid != expectedRowid or decLen != clen:
        return 0xDEAD0003'u64

      var verifyRng = rowSeeds[row]
      buildSyntheticRecord(verifyRng, globalId, srcRec)
      if not recordsEqual(addr srcRec, addr decRec):
        return 0xDEAD0004'u64
      gColA[row] = int32(decRec.cols[1].intVal)
      gColB[row] = decRec.cols[0].intVal
      h = fnvMix(h, cast[uint64](decRec.cols[0].intVal))
      if decRec.cols[3].len > 0:
        h = fnvMix(h, uint64(decRec.cols[3].bytes[0]))

    var matches = 0'i32
    let sum = sqlite_simd_scan_cols(addr gColA[0], addr gColB[0], ROWS_PER_PAGE, 1024, addr matches)
    h = fnvMix(h, sum)
    h = fnvMix(h, uint64(matches))

  result = h
