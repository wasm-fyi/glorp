type
  PgMsgKind* = enum
    pmStartup
    pmParse
    pmBind
    pmDescribe
    pmExecute
    pmClose
    pmSync
    pmTerminate
    pmAuth
    pmParamStatus
    pmBackendKey
    pmReadyForQuery
    pmParseComplete
    pmBindComplete
    pmCloseComplete
    pmParamDesc
    pmRowDesc
    pmDataRow
    pmCommandComplete
    pmPortalSuspended
    pmNoData
    pmErrorResponse

  PgColDesc* = object
    name*: string
    tableOid*: int32
    attrNum*: int16
    typeOid*: int32
    typeLen*: int16
    typeMod*: int32
    formatCode*: int16

  PgStmtEntry* = object
    name*: string
    sql*: string
    paramOids*: seq[int32]
    describeCount*: uint32
    active*: bool

  PgPortalEntry* = object
    name*: string
    stmtName*: string
    paramFormats*: seq[int16]
    paramRaw*: seq[seq[byte]]
    paramIsNull*: seq[bool]
    resultFormats*: seq[int16]
    cols*: seq[PgColDesc]
    rowsFetched*: uint32
    suspended*: bool
    active*: bool

  PgTupleValKind* = enum
    tvNull
    tvBool
    tvInt
    tvFloat
    tvText
    tvBytea
    tvNumeric

  PgTupleVal* = object
    kind*: PgTupleValKind
    iVal*: int64
    fVal*: float64
    sVal*: string
    bVal*: seq[byte]

  PgSessionState* = object
    protocolVersion*: int32
    txStatus*: char
    backendPid*: int32
    backendKey*: int32
    stmts*: seq[PgStmtEntry]
    portals*: seq[PgPortalEntry]
    startupParams*: seq[tuple[k: string, v: string]]
    lastSchema*: seq[PgColDesc]
    msgCount*: uint32
    rowCount*: uint32
    nullCount*: uint32
    errorCount*: uint32

const
  OID_BOOL* = 16'i32
  OID_BYTEA* = 17'i32
  OID_INT8* = 20'i32
  OID_INT2* = 21'i32
  OID_INT4* = 23'i32
  OID_TEXT* = 25'i32
  OID_FLOAT4* = 700'i32
  OID_FLOAT8* = 701'i32
  OID_VARCHAR* = 1043'i32
  OID_NUMERIC* = 1700'i32

proc readBE16*(buf: openArray[byte], off: int): uint16 {.inline.} =
  (uint16(buf[off]) shl 8) or uint16(buf[off + 1])

proc readBE16s*(buf: openArray[byte], off: int): int16 {.inline.} =
  cast[int16](readBE16(buf, off))

proc readBE32*(buf: openArray[byte], off: int): uint32 {.inline.} =
  (uint32(buf[off]) shl 24) or (uint32(buf[off + 1]) shl 16) or
  (uint32(buf[off + 2]) shl 8) or uint32(buf[off + 3])

proc readBE32s*(buf: openArray[byte], off: int): int32 {.inline.} =
  cast[int32](readBE32(buf, off))

proc readBE64s*(buf: openArray[byte], off: int): int64 {.inline.} =
  let hi = uint64(readBE32(buf, off))
  let lo = uint64(readBE32(buf, off + 4))
  cast[int64]((hi shl 32) or lo)

proc writeBE16*(dst: var seq[byte], v: uint16) {.inline.} =
  dst.add(byte((v shr 8) and 0xFF'u16))
  dst.add(byte(v and 0xFF'u16))

proc writeBE32*(dst: var seq[byte], v: uint32) {.inline.} =
  dst.add(byte((v shr 24) and 0xFF'u32))
  dst.add(byte((v shr 16) and 0xFF'u32))
  dst.add(byte((v shr 8) and 0xFF'u32))
  dst.add(byte(v and 0xFF'u32))

proc writeBE64*(dst: var seq[byte], v: uint64) {.inline.} =
  writeBE32(dst, uint32(v shr 32))
  writeBE32(dst, uint32(v and 0xFFFFFFFF'u64))

proc writeCStr*(dst: var seq[byte], s: string) =
  for ch in s:
    dst.add(byte(ord(ch)))
  dst.add(0'u8)

proc beginMsg*(dst: var seq[byte], tag: char): int =
  dst.add(byte(ord(tag)))
  let lenPos = dst.len
  writeBE32(dst, 0'u32)
  lenPos

proc endMsg*(dst: var seq[byte], lenPos: int) =
  let msgLen = uint32(dst.len - lenPos)
  dst[lenPos] = byte((msgLen shr 24) and 0xFF'u32)
  dst[lenPos + 1] = byte((msgLen shr 16) and 0xFF'u32)
  dst[lenPos + 2] = byte((msgLen shr 8) and 0xFF'u32)
  dst[lenPos + 3] = byte(msgLen and 0xFF'u32)

proc readCStr*(buf: openArray[byte], pos: var int, limit: int): string =
  let start = pos
  while pos < limit and buf[pos] != 0'u8:
    inc pos
  let n = pos - start
  result = newString(n)
  for i in 0 ..< n:
    result[i] = char(buf[start + i])
  if pos < limit and buf[pos] == 0'u8:
    inc pos

proc findStmt(s: PgSessionState, name: string): int =
  for i in 0 ..< s.stmts.len:
    if s.stmts[i].active and s.stmts[i].name == name:
      return i
  -1

proc findPortal(s: PgSessionState, name: string): int =
  for i in 0 ..< s.portals.len:
    if s.portals[i].active and s.portals[i].name == name:
      return i
  -1

proc upsertStmt(s: var PgSessionState, entry: PgStmtEntry) =
  let idx = findStmt(s, entry.name)
  if idx >= 0:
    s.stmts[idx] = entry
  else:
    s.stmts.add(entry)

proc upsertPortal(s: var PgSessionState, entry: PgPortalEntry) =
  let idx = findPortal(s, entry.name)
  if idx >= 0:
    s.portals[idx] = entry
  else:
    s.portals.add(entry)

proc fnv64*(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc hashStr(h: uint64, s: string): uint64 =
  result = fnv64(h, uint64(s.len))
  for ch in s:
    result = fnv64(result, uint64(ord(ch)))

proc parseDecimalI64(s: string): int64 =
  if s.len == 0: return 0
  var neg = false
  var idx = 0
  if s[0] == '-':
    neg = true
    idx = 1
  elif s[0] == '+':
    idx = 1
  var acc: int64 = 0
  while idx < s.len:
    let c = ord(s[idx]) - ord('0')
    if c >= 0 and c <= 9:
      acc = acc * 10 + int64(c)
    inc idx
  if neg: -acc else: acc

proc decodeTupleSlice*(buf: openArray[byte], off: int, length: int32, col: PgColDesc): PgTupleVal =
  if length < 0:
    return PgTupleVal(kind: tvNull)
  let n = int(length)
  if col.formatCode == 1:
    # Binary wire format
    case col.typeOid
    of OID_BOOL:
      return PgTupleVal(kind: tvBool, iVal: if n >= 1 and buf[off] != 0: 1 else: 0)
    of OID_INT2:
      let v = if n >= 2: readBE16s(buf, off) else: 0'i16
      return PgTupleVal(kind: tvInt, iVal: int64(v))
    of OID_INT4:
      let v = if n >= 4: readBE32s(buf, off) else: 0'i32
      return PgTupleVal(kind: tvInt, iVal: int64(v))
    of OID_INT8:
      let v = if n >= 8: readBE64s(buf, off) else: 0'i64
      return PgTupleVal(kind: tvInt, iVal: v)
    of OID_FLOAT4:
      let bits = if n >= 4: readBE32(buf, off) else: 0'u32
      let f = cast[float32](bits)
      return PgTupleVal(kind: tvFloat, fVal: float64(f))
    of OID_FLOAT8:
      let hi = if n >= 8: uint64(readBE32(buf, off)) else: 0'u64
      let lo = if n >= 8: uint64(readBE32(buf, off + 4)) else: 0'u64
      let f = cast[float64]((hi shl 32) or lo)
      return PgTupleVal(kind: tvFloat, fVal: f)
    of OID_NUMERIC:
      # PG binary numeric: ndigits(u16), weight(i16), sign(u16), dscale(u16), digits(u16[])
      if n >= 8:
        let ndigits = int(readBE16(buf, off))
        let weight = int(readBE16s(buf, off + 2))
        let sign = readBE16(buf, off + 4)
        let dscale = int(readBE16(buf, off + 6))
        var mant: int64 = 0
        for d in 0 ..< ndigits:
          if off + 8 + d * 2 + 1 < off + n:
            let dig = int64(readBE16(buf, off + 8 + d * 2))
            mant = mant * 10000 + dig
        if sign == 0x4000'u16: mant = -mant
        return PgTupleVal(kind: tvNumeric, iVal: mant xor (int64(weight) shl 48) xor (int64(dscale) shl 40))
      return PgTupleVal(kind: tvNumeric, iVal: 0)
    of OID_BYTEA:
      var raw = newSeq[byte](n)
      if n > 0:
        copyMem(addr raw[0], unsafeAddr buf[off], n)
      return PgTupleVal(kind: tvBytea, bVal: raw)
    else:
      var s = newString(n)
      if n > 0:
        copyMem(addr s[0], unsafeAddr buf[off], n)
      return PgTupleVal(kind: tvText, sVal: s)
  else:
    # Text wire format
    var s = newString(n)
    if n > 0:
      copyMem(addr s[0], unsafeAddr buf[off], n)
    case col.typeOid
    of OID_INT2, OID_INT4, OID_INT8:
      return PgTupleVal(kind: tvInt, iVal: parseDecimalI64(s))
    of OID_BOOL:
      return PgTupleVal(kind: tvBool, iVal: if s == "t" or s == "true": 1 else: 0)
    else:
      return PgTupleVal(kind: tvText, sVal: s)

proc processStartupPacket*(s: var PgSessionState, pkt: openArray[byte], hash: var uint64): int =
  if pkt.len < 8: return -1
  let totalLen = int(readBE32(pkt, 0))
  if totalLen < 8 or totalLen > pkt.len: return -1
  s.protocolVersion = readBE32s(pkt, 4)
  hash = fnv64(hash, uint64(uint32(s.protocolVersion)))
  var pos = 8
  while pos < totalLen and pkt[pos] != 0'u8:
    let k = readCStr(pkt, pos, totalLen)
    let v = readCStr(pkt, pos, totalLen)
    s.startupParams.add((k: k, v: v))
    hash = hashStr(hash, k)
    hash = hashStr(hash, v)
  inc s.msgCount
  totalLen

proc processFrontendStream*(s: var PgSessionState, stream: openArray[byte], hash: var uint64): uint32 =
  var pos = 0
  var parsed: uint32 = 0
  while pos + 5 <= stream.len:
    let tag = char(stream[pos])
    let msgLen = int(readBE32(stream, pos + 1))
    if msgLen < 4 or pos + 1 + msgLen > stream.len:
      break
    let bodyStart = pos + 5
    let bodyEnd = pos + 1 + msgLen
    var p = bodyStart
    inc parsed
    inc s.msgCount
    hash = fnv64(hash, uint64(ord(tag)))
    hash = fnv64(hash, uint64(msgLen))

    case tag
    of 'P':
      let stmtName = readCStr(stream, p, bodyEnd)
      let query = readCStr(stream, p, bodyEnd)
      let numParams = if p + 2 <= bodyEnd: int(readBE16s(stream, p)) else: 0
      p += 2
      var oids = newSeq[int32](numParams)
      for i in 0 ..< numParams:
        if p + 4 <= bodyEnd:
          oids[i] = readBE32s(stream, p)
          p += 4
          hash = fnv64(hash, uint64(uint32(oids[i])))
      s.upsertStmt(PgStmtEntry(name: stmtName, sql: query, paramOids: oids, active: true))
      hash = hashStr(hash, stmtName)
      hash = hashStr(hash, query)
    of 'B':
      let portalName = readCStr(stream, p, bodyEnd)
      let stmtName = readCStr(stream, p, bodyEnd)
      let nFmt = if p + 2 <= bodyEnd: int(readBE16s(stream, p)) else: 0
      p += 2
      var fmts = newSeq[int16](nFmt)
      for i in 0 ..< nFmt:
        if p + 2 <= bodyEnd:
          fmts[i] = readBE16s(stream, p)
          p += 2
      let nParams = if p + 2 <= bodyEnd: int(readBE16s(stream, p)) else: 0
      p += 2
      var rawParams = newSeq[seq[byte]](nParams)
      var isNull = newSeq[bool](nParams)
      for i in 0 ..< nParams:
        if p + 4 <= bodyEnd:
          let plen = readBE32s(stream, p)
          p += 4
          if plen < 0:
            isNull[i] = true
          else:
            let ln = int(plen)
            if p + ln <= bodyEnd:
              rawParams[i] = newSeq[byte](ln)
              if ln > 0:
                copyMem(addr rawParams[i][0], unsafeAddr stream[p], ln)
              p += ln
              hash = fnv64(hash, uint64(ln))
      let nResFmt = if p + 2 <= bodyEnd: int(readBE16s(stream, p)) else: 0
      p += 2
      var resFmts = newSeq[int16](nResFmt)
      for i in 0 ..< nResFmt:
        if p + 2 <= bodyEnd:
          resFmts[i] = readBE16s(stream, p)
          p += 2
      s.upsertPortal(PgPortalEntry(
        name: portalName,
        stmtName: stmtName,
        paramFormats: fmts,
        paramRaw: rawParams,
        paramIsNull: isNull,
        resultFormats: resFmts,
        active: true
      ))
      hash = hashStr(hash, portalName)
      hash = hashStr(hash, stmtName)
    of 'D':
      let kind = if p < bodyEnd: char(stream[p]) else: '?'
      inc p
      let name = readCStr(stream, p, bodyEnd)
      if kind == 'S':
        let idx = findStmt(s, name)
        if idx >= 0: inc s.stmts[idx].describeCount
      hash = fnv64(hash, uint64(ord(kind)))
      hash = hashStr(hash, name)
    of 'E':
      let portalName = readCStr(stream, p, bodyEnd)
      let maxRows = if p + 4 <= bodyEnd: readBE32s(stream, p) else: 0'i32
      let idx = findPortal(s, portalName)
      if idx >= 0:
        inc s.portals[idx].rowsFetched
        s.portals[idx].suspended = maxRows > 0
      hash = hashStr(hash, portalName)
      hash = fnv64(hash, uint64(uint32(maxRows)))
    of 'C':
      let kind = if p < bodyEnd: char(stream[p]) else: '?'
      inc p
      let name = readCStr(stream, p, bodyEnd)
      if kind == 'S':
        let idx = findStmt(s, name)
        if idx >= 0: s.stmts[idx].active = false
      elif kind == 'P':
        let idx = findPortal(s, name)
        if idx >= 0: s.portals[idx].active = false
      hash = fnv64(hash, uint64(ord(kind)))
    of 'S', 'X':
      hash = fnv64(hash, uint64(ord(tag)) * 31'u64)
    else:
      discard

    pos = bodyEnd
  parsed

proc processBackendStream*(s: var PgSessionState, stream: openArray[byte], hash: var uint64): uint32 =
  var pos = 0
  var parsed: uint32 = 0
  while pos + 5 <= stream.len:
    let tag = char(stream[pos])
    let msgLen = int(readBE32(stream, pos + 1))
    if msgLen < 4 or pos + 1 + msgLen > stream.len:
      break
    let bodyStart = pos + 5
    let bodyEnd = pos + 1 + msgLen
    var p = bodyStart
    inc parsed
    inc s.msgCount
    hash = fnv64(hash, uint64(ord(tag)))

    case tag
    of 'R':
      if p + 4 <= bodyEnd:
        let authCode = readBE32s(stream, p)
        hash = fnv64(hash, uint64(uint32(authCode)))
    of 'S':
      let k = readCStr(stream, p, bodyEnd)
      let v = readCStr(stream, p, bodyEnd)
      hash = hashStr(hash, k)
      hash = hashStr(hash, v)
    of 'K':
      if p + 8 <= bodyEnd:
        s.backendPid = readBE32s(stream, p)
        s.backendKey = readBE32s(stream, p + 4)
        hash = fnv64(hash, uint64(uint32(s.backendPid)))
        hash = fnv64(hash, uint64(uint32(s.backendKey)))
    of 'Z':
      if p < bodyEnd:
        s.txStatus = char(stream[p])
        hash = fnv64(hash, uint64(ord(s.txStatus)))
    of '1', '2', '3', 'n', 's':
      hash = fnv64(hash, uint64(ord(tag)) * 131'u64)
    of 't':
      if p + 2 <= bodyEnd:
        let nParams = int(readBE16s(stream, p))
        p += 2
        for i in 0 ..< nParams:
          if p + 4 <= bodyEnd:
            hash = fnv64(hash, uint64(readBE32(stream, p)))
            p += 4
    of 'T':
      if p + 2 <= bodyEnd:
        let nCols = int(readBE16s(stream, p))
        p += 2
        var cols = newSeq[PgColDesc](nCols)
        for i in 0 ..< nCols:
          let cname = readCStr(stream, p, bodyEnd)
          if p + 18 <= bodyEnd:
            let tblOid = readBE32s(stream, p)
            let attNum = readBE16s(stream, p + 4)
            let typOid = readBE32s(stream, p + 6)
            let typLen = readBE16s(stream, p + 10)
            let typMod = readBE32s(stream, p + 12)
            let fmt = readBE16s(stream, p + 16)
            p += 18
            cols[i] = PgColDesc(
              name: cname, tableOid: tblOid, attrNum: attNum,
              typeOid: typOid, typeLen: typLen, typeMod: typMod, formatCode: fmt
            )
            hash = hashStr(hash, cname)
            hash = fnv64(hash, uint64(uint32(typOid)))
            hash = fnv64(hash, uint64(uint16(fmt)))
        s.lastSchema = cols
    of 'D':
      if p + 2 <= bodyEnd:
        let nCols = int(readBE16s(stream, p))
        p += 2
        inc s.rowCount
        for c in 0 ..< nCols:
          if p + 4 > bodyEnd: break
          let clen = readBE32s(stream, p)
          p += 4
          let colDesc = if c < s.lastSchema.len: s.lastSchema[c]
                        else: PgColDesc(typeOid: OID_TEXT, formatCode: 0)
          if clen < 0:
            inc s.nullCount
            hash = fnv64(hash, 0xFFFFFFFF'u64)
          else:
            let ln = int(clen)
            if p + ln <= bodyEnd:
              let val = decodeTupleSlice(stream, p, clen, colDesc)
              case val.kind
              of tvNull: hash = fnv64(hash, 0)
              of tvBool, tvInt, tvNumeric: hash = fnv64(hash, cast[uint64](val.iVal))
              of tvFloat: hash = fnv64(hash, cast[uint64](val.fVal))
              of tvText: hash = hashStr(hash, val.sVal)
              of tvBytea:
                hash = fnv64(hash, uint64(val.bVal.len))
                for b in val.bVal: hash = fnv64(hash, uint64(b))
              p += ln
    of 'C':
      let tagStr = readCStr(stream, p, bodyEnd)
      hash = hashStr(hash, tagStr)
    of 'E':
      inc s.errorCount
      while p < bodyEnd and stream[p] != 0'u8:
        let ftype = char(stream[p])
        inc p
        let fval = readCStr(stream, p, bodyEnd)
        hash = fnv64(hash, uint64(ord(ftype)))
        hash = hashStr(hash, fval)
    else:
      discard

    pos = bodyEnd
  parsed
