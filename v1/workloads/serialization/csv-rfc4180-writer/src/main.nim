{.push checks: off.}

import csv_writer

var
  gWriter: CsvWriter
  gParsed: CsvParsedTable
  gCellBuf: array[MAX_CELL_LEN, byte]

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc fnv1a64Bytes(h: uint64, data: openArray[byte]): uint64 {.inline.} =
  var acc = h
  for i in 0 ..< data.len:
    acc = acc xor uint64(data[i])
    acc *= 1099511628211'u64
  acc

proc matchAscii(a: openArray[byte], b: cstring, bLen: int): bool =
  if a.len != bLen: return false
  for i in 0 ..< bLen:
    if a[i] != byte(b[i]): return false
  true

proc emitCStrField(w: var CsvWriter, s: cstring, n: int, isFirst: bool) =
  for i in 0 ..< n:
    gCellBuf[i] = byte(s[i])
  w.emitField(toOpenArray(gCellBuf, 0, n - 1), isFirst)

proc verifyRfc4180KAT(): bool =
  gWriter.initCsvWriter(byte(','), true)

  # Row 1: header
  gWriter.emitCStrField("id", 2, true)
  gWriter.emitCStrField("name", 4, false)
  gWriter.emitCStrField("note", 4, false)
  gWriter.endRow()

  # Row 2: embedded comma, doubled quotes, CRLF, and formula injection '=SUM(A1:A2)'
  gWriter.emitCStrField("1", 1, true)
  gWriter.emitCStrField("Ada, \"Lovelace\"", 15, false)
  gWriter.emitCStrField("=SUM(A1:A2)", 11, false)
  gWriter.endRow()

  let expected: cstring = "id,name,note\r\n1,\"Ada, \"\"Lovelace\"\"\",\"'=SUM(A1:A2)\"\r\n"
  let expLen = 52
  if int(gWriter.len) != expLen:
    return false
  if not matchAscii(toOpenArray(gWriter.buf, 0, expLen - 1), expected, expLen):
    return false

  if not parseCsvTable(toOpenArray(gWriter.buf, 0, int(gWriter.len) - 1), byte(','), gParsed):
    return false
  if gParsed.numRows != 2 or gParsed.rowCols[0] != 3 or gParsed.rowCols[1] != 3:
    return false

  let c11 = gParsed.cells[1 * MAX_COLS + 1]
  if not matchAscii(toOpenArray(gParsed.arena, int(c11.off), int(c11.off + c11.len) - 1), "Ada, \"Lovelace\"", 15):
    return false
  let c12 = gParsed.cells[1 * MAX_COLS + 2]
  if not matchAscii(toOpenArray(gParsed.arena, int(c12.off), int(c12.off + c12.len) - 1), "'=SUM(A1:A2)", 12):
    return false
  true

proc appendBytes(dst: var array[MAX_CELL_LEN, byte], pos: var int, s: cstring, n: int) =
  for i in 0 ..< n:
    if pos < MAX_CELL_LEN:
      dst[pos] = byte(s[i])
      pos += 1

proc benchmark*(): uint64 {.exportc.} =
  if not verifyRfc4180KAT():
    return 0xDEAD0001'u64

  var checksum = 14695981039346656037'u64
  var rng = 0x4353565F52464334'u64

  for round in 0 ..< 24:
    let delim = if (round and 1) == 0: byte(',') else: byte(';')
    let escapeF = (round and 2) == 0
    gWriter.initCsvWriter(delim, escapeF)

    # Header row
    gWriter.emitCStrField("row_id", 6, true)
    gWriter.emitCStrField("account", 7, false)
    gWriter.emitCStrField("payload", 7, false)
    gWriter.emitCStrField("delta", 5, false)
    gWriter.emitCStrField("memo", 4, false)
    gWriter.endRow()

    let nRows = 16 + (round mod 20)
    for r in 0 ..< nRows:
      gWriter.emitIntField(int64(round * 100 + r), true)

      # Account field with quotes/commas/prefixes
      var pos = 0
      let prefixKind = int(splitmix64(rng) and 7'u64)
      if prefixKind == 0:
        appendBytes(gCellBuf, pos, "=cmd|", 5)
      elif prefixKind == 1:
        appendBytes(gCellBuf, pos, "+1234", 5)
      elif prefixKind == 2:
        appendBytes(gCellBuf, pos, "@SUM", 4)
      elif prefixKind == 3:
        appendBytes(gCellBuf, pos, "-exec", 5)
      else:
        appendBytes(gCellBuf, pos, "acct_", 5)
      appendBytes(gCellBuf, pos, "shard", 5)
      gCellBuf[pos] = byte('0'.ord + (r mod 10))
      pos += 1
      gWriter.emitField(toOpenArray(gCellBuf, 0, pos - 1), false)

      # Payload field with embedded delimiters, quotes, and CRLF/LF newlines
      pos = 0
      appendBytes(gCellBuf, pos, "kv:\"alpha", 9)
      gCellBuf[pos] = delim
      pos += 1
      appendBytes(gCellBuf, pos, "beta\"\nline2", 11)
      gWriter.emitField(toOpenArray(gCellBuf, 0, pos - 1), false)

      let delta = int64(splitmix64(rng) and 0xFFFF'u64) - 32768
      gWriter.emitIntField(delta, false)

      # Memo field alternating plain vs quoted
      pos = 0
      if (r and 1) == 0:
        appendBytes(gCellBuf, pos, "settled_ok", 10)
      else:
        appendBytes(gCellBuf, pos, "reconcile, \"tier-1\"", 19)
      gWriter.emitField(toOpenArray(gCellBuf, 0, pos - 1), false)
      gWriter.endRow()

    if not parseCsvTable(toOpenArray(gWriter.buf, 0, int(gWriter.len) - 1), delim, gParsed):
      return 0xDEAD0002'u64
    if int(gParsed.numRows) != nRows + 1:
      return 0xDEAD0003'u64
    for r in 0 ..< int(gParsed.numRows):
      if gParsed.rowCols[r] != 5:
        return 0xDEAD0004'u64

    checksum = fnv1a64Bytes(checksum, toOpenArray(gWriter.buf, 0, int(gWriter.len) - 1))
    checksum = fnv1a64Bytes(checksum, toOpenArray(gParsed.arena, 0, int(gParsed.arenaLen) - 1))

  checksum
