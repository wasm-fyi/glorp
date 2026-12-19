{.push checks: off.}

import vlq

const
  MaxMappings* = 2048

type
  MappingEntry* = object
    genLine*: int32
    genCol*: int32
    srcFile*: int32
    srcLine*: int32
    srcCol*: int32
    nameIdx*: int32

  SourceMapTable* = object
    entries*: array[MaxMappings, MappingEntry]
    count*: int32
    lineCount*: int32
    unmappedCount*: int32

  DeltaState = object
    genCol: int32
    srcFile: int32
    srcLine: int32
    srcCol: int32
    nameIdx: int32

proc parseMappings*(
  buf: ptr UncheckedArray[uint8],
  bufLen: int32,
  table: var SourceMapTable
): bool =
  table.count = 0
  table.lineCount = 1
  table.unmappedCount = 0

  var st = DeltaState(genCol: 0, srcFile: 0, srcLine: 0, srcCol: 0, nameIdx: 0)
  var curLine: int32 = 0
  var pos: int32 = 0

  while pos < bufLen:
    let ch = buf[pos]
    if ch == uint8(';'):
      inc curLine
      inc table.lineCount
      st.genCol = 0
      inc pos
      continue
    if ch == uint8(','):
      inc pos
      continue

    # Parse 1, 4, or 5 VLQ fields for one segment
    var fields: array[5, int32]
    var nFields: int32 = 0
    while pos < bufLen and buf[pos] != uint8(',') and buf[pos] != uint8(';'):
      if nFields >= 5:
        return false
      var v: int32 = 0
      if not decodeVlq(buf, pos, bufLen, v):
        return false
      fields[nFields] = v
      inc nFields

    if nFields != 1 and nFields != 4 and nFields != 5:
      return false

    st.genCol += fields[0]
    if st.genCol < 0:
      return false

    if nFields == 1:
      inc table.unmappedCount
      if table.count < MaxMappings:
        table.entries[table.count] = MappingEntry(
          genLine: curLine,
          genCol: st.genCol,
          srcFile: -1,
          srcLine: -1,
          srcCol: -1,
          nameIdx: -1
        )
        inc table.count
    else:
      st.srcFile += fields[1]
      st.srcLine += fields[2]
      st.srcCol += fields[3]
      var sym: int32 = -1
      if nFields == 5:
        st.nameIdx += fields[4]
        sym = st.nameIdx

      if st.srcFile < 0 or st.srcLine < 0 or st.srcCol < 0:
        return false

      if table.count >= MaxMappings:
        return false
      table.entries[table.count] = MappingEntry(
        genLine: curLine,
        genCol: st.genCol,
        srcFile: st.srcFile,
        srcLine: st.srcLine,
        srcCol: st.srcCol,
        nameIdx: sym
      )
      inc table.count

    if pos < bufLen and buf[pos] == uint8(','):
      inc pos

  true

# Binary search resolving compiled Wasm (genLine, genCol) offset -> greatest mapping <= target
proc resolveOffset*(table: SourceMapTable, genLine, genCol: int32): int32 =
  if table.count == 0:
    return -1
  var lo: int32 = 0
  var hi: int32 = table.count - 1
  var best: int32 = -1

  while lo <= hi:
    let mid = lo + ((hi - lo) shr 1)
    let e = table.entries[mid]
    let cmp =
      if e.genLine < genLine: -1
      elif e.genLine > genLine: 1
      elif e.genCol < genCol: -1
      elif e.genCol > genCol: 1
      else: 0
    if cmp <= 0:
      best = mid
      lo = mid + 1
    else:
      hi = mid - 1

  best
