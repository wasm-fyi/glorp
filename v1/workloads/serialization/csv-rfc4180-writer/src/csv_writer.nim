{.push checks: off.}

const
  MAX_CSV_OUT* = 32768
  MAX_CELL_LEN* = 256
  MAX_COLS* = 16
  MAX_ROWS* = 64

type
  CsvWriter* = object
    buf*: array[MAX_CSV_OUT, byte]
    len*: int32
    delimiter*: byte
    quoteChar*: byte
    escapeFormulas*: bool
    quoteMask*: array[4, uint64]   # 256-bit byte bitmask for quoting triggers
    formulaMask*: array[4, uint64] # 256-bit byte bitmask for formula-injection prefixes

  CsvParsedCell* = object
    off*: int32
    len*: int32

  CsvParsedTable* = object
    arena*: array[MAX_CSV_OUT, byte]
    arenaLen*: int32
    cells*: array[MAX_ROWS * MAX_COLS, CsvParsedCell]
    rowCols*: array[MAX_ROWS, int32]
    numRows*: int32

proc setMaskBit(mask: var array[4, uint64], b: byte) {.inline.} =
  let w = int(b shr 6)
  let bit = uint64(b and 63'u8)
  mask[w] = mask[w] or (1'u64 shl bit)

proc hasMaskBit(mask: array[4, uint64], b: byte): bool {.inline.} =
  let w = int(b shr 6)
  let bit = uint64(b and 63'u8)
  ((mask[w] shr bit) and 1'u64) != 0'u64

proc initCsvWriter*(w: var CsvWriter, delimiter: byte = byte(','), escapeFormulas: bool = true) =
  w.len = 0
  w.delimiter = delimiter
  w.quoteChar = byte('"')
  w.escapeFormulas = escapeFormulas
  for i in 0 ..< 4:
    w.quoteMask[i] = 0'u64
    w.formulaMask[i] = 0'u64
  # RFC 4180 quoting triggers: delimiter, quoteChar, CR, LF
  setMaskBit(w.quoteMask, delimiter)
  setMaskBit(w.quoteMask, byte('"'))
  setMaskBit(w.quoteMask, byte('\r'))
  setMaskBit(w.quoteMask, byte('\n'))
  # OWASP CSV / formula injection triggers: '=', '+', '-', '@', '\t', '\r'
  setMaskBit(w.formulaMask, byte('='))
  setMaskBit(w.formulaMask, byte('+'))
  setMaskBit(w.formulaMask, byte('-'))
  setMaskBit(w.formulaMask, byte('@'))
  setMaskBit(w.formulaMask, byte('\t'))
  setMaskBit(w.formulaMask, byte('\r'))

proc emitByte(w: var CsvWriter, b: byte) {.inline.} =
  if w.len < MAX_CSV_OUT:
    w.buf[w.len] = b
    w.len += 1

proc emitField*(w: var CsvWriter, data: openArray[byte], isFirstCol: bool) =
  if not isFirstCol:
    w.emitByte(w.delimiter)

  let n = data.len
  let needsFormulaGuard = w.escapeFormulas and n > 0 and hasMaskBit(w.formulaMask, data[0])

  var needsQuote = needsFormulaGuard
  if not needsQuote:
    for i in 0 ..< n:
      if hasMaskBit(w.quoteMask, data[i]):
        needsQuote = true
        break

  if not needsQuote:
    for i in 0 ..< n:
      w.emitByte(data[i])
    return

  w.emitByte(w.quoteChar)
  if needsFormulaGuard:
    w.emitByte(byte('\''))
  for i in 0 ..< n:
    let ch = data[i]
    if ch == w.quoteChar:
      w.emitByte(w.quoteChar)
      w.emitByte(w.quoteChar)
    else:
      w.emitByte(ch)
  w.emitByte(w.quoteChar)

proc emitIntField*(w: var CsvWriter, v: int64, isFirstCol: bool) =
  var tmp: array[32, byte]
  var idx = 31
  var neg = false
  var uv: uint64
  if v < 0:
    neg = true
    uv = uint64(-(v + 1)) + 1'u64
  else:
    uv = uint64(v)
  if uv == 0'u64:
    tmp[idx] = byte('0')
    idx -= 1
  else:
    while uv > 0'u64:
      let d = uv mod 10'u64
      tmp[idx] = byte('0'.ord + int(d))
      idx -= 1
      uv = uv div 10'u64
  if neg:
    tmp[idx] = byte('-')
    idx -= 1
  let start = idx + 1
  let count = 32 - start
  # Numeric negative numbers are safe when formula-escaping is disabled or emitted directly without prefix
  if not isFirstCol:
    w.emitByte(w.delimiter)
  for i in start ..< (start + count):
    w.emitByte(tmp[i])

proc endRow*(w: var CsvWriter) {.inline.} =
  w.emitByte(byte('\r'))
  w.emitByte(byte('\n'))

# RFC 4180 verifying parser (supports quoted fields, doubled quotes, embedded CRLF/LF)
proc parseCsvTable*(src: openArray[byte], delimiter: byte, tbl: var CsvParsedTable): bool =
  tbl.arenaLen = 0
  tbl.numRows = 0
  for r in 0 ..< MAX_ROWS:
    tbl.rowCols[r] = 0

  var pos = 0
  let total = src.len
  var rowIdx: int32 = 0
  var colIdx: int32 = 0

  while pos < total:
    if rowIdx >= MAX_ROWS or colIdx >= MAX_COLS:
      return false
    let cellOff = tbl.arenaLen
    var cellLen: int32 = 0

    if src[pos] == byte('"'):
      pos += 1
      var closed = false
      while pos < total:
        let ch = src[pos]
        if ch == byte('"'):
          if pos + 1 < total and src[pos + 1] == byte('"'):
            if tbl.arenaLen >= MAX_CSV_OUT: return false
            tbl.arena[tbl.arenaLen] = byte('"')
            tbl.arenaLen += 1
            cellLen += 1
            pos += 2
          else:
            pos += 1
            closed = true
            break
        else:
          if tbl.arenaLen >= MAX_CSV_OUT: return false
          tbl.arena[tbl.arenaLen] = ch
          tbl.arenaLen += 1
          cellLen += 1
          pos += 1
      if not closed:
        return false
    else:
      while pos < total:
        let ch = src[pos]
        if ch == delimiter or ch == byte('\r') or ch == byte('\n'):
          break
        if ch == byte('"'):
          return false
        if tbl.arenaLen >= MAX_CSV_OUT: return false
        tbl.arena[tbl.arenaLen] = ch
        tbl.arenaLen += 1
        cellLen += 1
        pos += 1

    let slot = int(rowIdx) * MAX_COLS + int(colIdx)
    tbl.cells[slot].off = cellOff
    tbl.cells[slot].len = cellLen
    colIdx += 1

    if pos < total and src[pos] == delimiter:
      pos += 1
      # Trailing empty field before EOF or CRLF
      if pos == total or src[pos] == byte('\r') or src[pos] == byte('\n'):
        if colIdx >= MAX_COLS: return false
        let eSlot = int(rowIdx) * MAX_COLS + int(colIdx)
        tbl.cells[eSlot].off = tbl.arenaLen
        tbl.cells[eSlot].len = 0
        colIdx += 1
    if pos < total and src[pos] == byte('\r'):
      if pos + 1 >= total or src[pos + 1] != byte('\n'):
        return false
      pos += 2
      tbl.rowCols[rowIdx] = colIdx
      rowIdx += 1
      colIdx = 0
    elif pos < total and src[pos] == byte('\n'):
      pos += 1
      tbl.rowCols[rowIdx] = colIdx
      rowIdx += 1
      colIdx = 0
    elif pos == total and colIdx > 0:
      tbl.rowCols[rowIdx] = colIdx
      rowIdx += 1
      colIdx = 0

  tbl.numRows = rowIdx
  true
