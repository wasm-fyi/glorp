import fsst_table

proc fsst_write_sym8(dst: ptr uint8, word: uint64) {.importc.}

type
  FsstColumn* = object
    payload*: seq[uint8]
    offsets*: seq[uint32]
    origSizes*: seq[uint32]

proc compressColumn*(tbl: FsstTable, strs: seq[seq[uint8]]): FsstColumn =
  var col: FsstColumn
  col.offsets = newSeq[uint32](strs.len + 1)
  col.origSizes = newSeq[uint32](strs.len)
  col.payload = newSeqOfCap[uint8](65536)

  for idx, s in strs:
    col.offsets[idx] = uint32(col.payload.len)
    col.origSizes[idx] = uint32(s.len)
    if s.len == 0: continue
    let p = cast[ptr UncheckedArray[uint8]](unsafeAddr s[0])
    var pos = 0
    while pos < s.len:
      var mlen = 1
      let code = findLongestSymbol(tbl, p, pos, s.len, mlen)
      if code == uint16(EscCode):
        col.payload.add(EscCode)
        col.payload.add(s[pos])
      else:
        col.payload.add(uint8(code))
      pos += mlen
  col.offsets[strs.len] = uint32(col.payload.len)
  col

proc decompressOne*(tbl: FsstTable, col: FsstColumn, idx: int, outBuf: var seq[uint8]): int =
  let startOff = int(col.offsets[idx])
  let endOff = int(col.offsets[idx + 1])
  let expectedLen = int(col.origSizes[idx])
  if outBuf.len < expectedLen + 16:
    outBuf.setLen(expectedLen + 16)

  var outPos = 0
  var p = startOff
  let baseOut = cast[ptr UncheckedArray[uint8]](addr outBuf[0])
  while p < endOff:
    let code = col.payload[p]
    if code == EscCode:
      outBuf[outPos] = col.payload[p + 1]
      inc outPos
      p += 2
    else:
      let sym = tbl.symbols[int(code)]
      fsst_write_sym8(addr baseOut[outPos], sym.word)
      outPos += int(sym.len)
      inc p
  outPos
