proc simd_scan_vchar_or_ctl*(buf: ptr uint8, len: int32): int32 {.importc.}
proc simd_scan_crlf*(buf: ptr uint8, len: int32): int32 {.importc.}
proc simd_scan_token*(buf: ptr uint8, len: int32): int32 {.importc.}
proc simd_hdr_eq_ci*(a, b: ptr uint8, len: int32): int32 {.importc.}
proc simd_http_fnv64*(h: uint64, data: ptr uint8, len: int32): uint64 {.importc.}

const
  StatusOk*      = 1'i32
  StatusPartial* = -2'i32
  StatusError*   = -1'i32

type
  HttpSlice* = object
    off*: int32
    len*: int32

  HttpHeader* = object
    name*: HttpSlice
    val*: HttpSlice

  HttpMessage* = object
    isResponse*: bool
    methodSlice*: HttpSlice
    pathSlice*: HttpSlice
    statusCode*: int32
    reasonSlice*: HttpSlice
    minorVersion*: int32
    headers*: seq[HttpHeader]
    contentLength*: int64
    isChunked*: bool

  ParseResult* = tuple[status: int32, consumed: int32]

proc expectEol(p: ptr UncheckedArray[uint8], pos: int32, total: int32): ParseResult {.noinline.} =
  if pos >= total:
    return (StatusPartial, pos)
  if p[pos] == uint8('\r'):
    if pos + 1 >= total:
      return (StatusPartial, pos)
    if p[pos + 1] != uint8('\n'):
      return (StatusError, pos)
    return (StatusOk, pos + 2)
  elif p[pos] == uint8('\n'):
    return (StatusOk, pos + 1)
  else:
    return (StatusError, pos)

proc scanHeaderValue(p: ptr UncheckedArray[uint8], start: int32, total: int32): tuple[status: int32, valEnd: int32, nextPos: int32] {.noinline.} =
  var cur = start
  while cur < total:
    let adv = simd_scan_vchar_or_ctl(addr p[cur], total - cur)
    cur += adv
    if cur >= total:
      return (StatusPartial, cur, cur)
    let c = p[cur]
    if c == uint8('\t'):
      inc cur
      continue
    if c == uint8('\r') or c == uint8('\n'):
      # Trim trailing OWS (SP / HTAB)
      var ve = cur
      while ve > start and (p[ve - 1] == uint8(' ') or p[ve - 1] == uint8('\t')):
        dec ve
      let eol = expectEol(p, cur, total)
      if eol.status != StatusOk:
        return (eol.status, ve, cur)
      return (StatusOk, ve, eol.consumed)
    # Illegal CTL character (< 0x20 other than \t/\r/\n, or 0x7F)
    return (StatusError, cur, cur)
  return (StatusPartial, cur, cur)

proc hdrNameIs(p: ptr UncheckedArray[uint8], s: HttpSlice, lit: string): bool {.inline.} =
  if int(s.len) != lit.len:
    return false
  simd_hdr_eq_ci(addr p[s.off], cast[ptr uint8](unsafeAddr lit[0]), s.len) != 0

proc hdrValHasCi(p: ptr UncheckedArray[uint8], s: HttpSlice, lit: string): bool {.inline.} =
  if int(s.len) < lit.len:
    return false
  let n = int32(lit.len)
  let lp = cast[ptr uint8](unsafeAddr lit[0])
  for i in 0 .. (int(s.len) - lit.len):
    if simd_hdr_eq_ci(addr p[s.off + int32(i)], lp, n) != 0:
      return true
  false

proc parseDecimalI64(p: ptr UncheckedArray[uint8], s: HttpSlice): tuple[ok: bool, val: int64] =
  if s.len <= 0:
    return (false, 0'i64)
  var v = 0'i64
  for i in 0'i32 ..< s.len:
    let c = p[s.off + i]
    if c < uint8('0') or c > uint8('9'):
      return (false, 0'i64)
    v = v * 10'i64 + int64(c - uint8('0'))
  (true, v)

proc parseHeaders*(p: ptr UncheckedArray[uint8], startPos: int32, total: int32, msg: var HttpMessage): ParseResult =
  var pos = startPos
  msg.headers.setLen(0)
  msg.contentLength = -1'i64
  msg.isChunked = false

  while true:
    if pos >= total:
      return (StatusPartial, pos)
    if p[pos] == uint8('\r') or p[pos] == uint8('\n'):
      let eol = expectEol(p, pos, total)
      if eol.status != StatusOk:
        return (eol.status, pos)
      return (StatusOk, eol.consumed)

    # RFC 9112 forbids obs-fold at start of header line (unless continuing previous header)
    if p[pos] == uint8(' ') or p[pos] == uint8('\t'):
      return (StatusError, pos)

    let tokLen = simd_scan_token(addr p[pos], total - pos)
    if tokLen == 0:
      return (StatusError, pos)
    let nameSlice = HttpSlice(off: pos, len: tokLen)
    pos += tokLen
    if pos >= total:
      return (StatusPartial, pos)
    # Must be immediately followed by ':' (no whitespace before colon!)
    if p[pos] != uint8(':'):
      return (StatusError, pos)
    inc pos

    # Skip leading OWS
    while pos < total and (p[pos] == uint8(' ') or p[pos] == uint8('\t')):
      inc pos

    let valRes = scanHeaderValue(p, pos, total)
    if valRes.status != StatusOk:
      return (valRes.status, pos)

    let valSlice = HttpSlice(off: pos, len: valRes.valEnd - pos)
    pos = valRes.nextPos

    let hdr = HttpHeader(name: nameSlice, val: valSlice)
    msg.headers.add(hdr)

    if hdrNameIs(p, nameSlice, "content-length"):
      let cl = parseDecimalI64(p, valSlice)
      if not cl.ok:
        return (StatusError, pos)
      msg.contentLength = cl.val
    elif hdrNameIs(p, nameSlice, "transfer-encoding"):
      if hdrValHasCi(p, valSlice, "chunked"):
        msg.isChunked = true

proc parseHttpVersion(p: ptr UncheckedArray[uint8], pos: int32, total: int32): tuple[status: int32, minor: int32, nextPos: int32] =
  if pos + 8 > total:
    return (StatusPartial, 0'i32, pos)
  if p[pos] != uint8('H') or p[pos+1] != uint8('T') or p[pos+2] != uint8('T') or
     p[pos+3] != uint8('P') or p[pos+4] != uint8('/') or p[pos+5] != uint8('1') or
     p[pos+6] != uint8('.'):
    return (StatusError, 0'i32, pos)
  let m = p[pos+7]
  if m < uint8('0') or m > uint8('1'):
    return (StatusError, 0'i32, pos)
  (StatusOk, int32(m - uint8('0')), pos + 8)

proc parseRequest*(buf: openArray[uint8], msg: var HttpMessage): ParseResult =
  let total = int32(buf.len)
  if total == 0:
    return (StatusPartial, 0'i32)
  let p = cast[ptr UncheckedArray[uint8]](unsafeAddr buf[0])
  msg.isResponse = false

  var pos = 0'i32
  let mLen = simd_scan_token(addr p[pos], total - pos)
  if mLen == 0:
    return (StatusError, pos)
  msg.methodSlice = HttpSlice(off: pos, len: mLen)
  pos += mLen
  if pos >= total:
    return (StatusPartial, pos)
  if p[pos] != uint8(' '):
    return (StatusError, pos)
  inc pos

  # Request target: printable ASCII (0x21..0x7E)
  let pathStart = pos
  while pos < total:
    let adv = simd_scan_vchar_or_ctl(addr p[pos], total - pos)
    let stop = pos + adv
    # Also stop at first ' ' inside [pos..stop)
    var sp = pos
    while sp < stop and p[sp] != uint8(' '):
      inc sp
    pos = sp
    if pos < stop:
      break
    if pos >= total:
      return (StatusPartial, pos)
    return (StatusError, pos)
  if pos == pathStart:
    return (StatusError, pos)
  msg.pathSlice = HttpSlice(off: pathStart, len: pos - pathStart)
  if pos >= total:
    return (StatusPartial, pos)
  if p[pos] != uint8(' '):
    return (StatusError, pos)
  inc pos

  let ver = parseHttpVersion(p, pos, total)
  if ver.status != StatusOk:
    return (ver.status, pos)
  msg.minorVersion = ver.minor
  pos = ver.nextPos

  let eol = expectEol(p, pos, total)
  if eol.status != StatusOk:
    return (eol.status, pos)
  pos = eol.consumed

  parseHeaders(p, pos, total, msg)

proc parseResponse*(buf: openArray[uint8], msg: var HttpMessage): ParseResult =
  let total = int32(buf.len)
  if total == 0:
    return (StatusPartial, 0'i32)
  let p = cast[ptr UncheckedArray[uint8]](unsafeAddr buf[0])
  msg.isResponse = true

  let ver = parseHttpVersion(p, 0'i32, total)
  if ver.status != StatusOk:
    return (ver.status, 0'i32)
  msg.minorVersion = ver.minor
  var pos = ver.nextPos
  if pos >= total:
    return (StatusPartial, pos)
  if p[pos] != uint8(' '):
    return (StatusError, pos)
  inc pos

  if pos + 3 > total:
    return (StatusPartial, pos)
  var code = 0'i32
  for i in 0'i32 ..< 3'i32:
    let d = p[pos + i]
    if d < uint8('0') or d > uint8('9'):
      return (StatusError, pos)
    code = code * 10 + int32(d - uint8('0'))
  msg.statusCode = code
  pos += 3

  if pos < total and p[pos] == uint8(' '):
    inc pos
    let rStart = pos
    let adv = simd_scan_crlf(addr p[pos], total - pos)
    pos += adv
    msg.reasonSlice = HttpSlice(off: rStart, len: pos - rStart)
  else:
    msg.reasonSlice = HttpSlice(off: pos, len: 0)

  let eol = expectEol(p, pos, total)
  if eol.status != StatusOk:
    return (eol.status, pos)
  pos = eol.consumed

  parseHeaders(p, pos, total, msg)

proc decodeChunked*(buf: openArray[uint8], decodedOut: var seq[uint8]): ParseResult =
  decodedOut.setLen(0)
  let total = int32(buf.len)
  if total == 0:
    return (StatusPartial, 0'i32)
  let p = cast[ptr UncheckedArray[uint8]](unsafeAddr buf[0])
  var pos = 0'i32

  while true:
    if pos >= total:
      return (StatusPartial, pos)
    let crlfOff = simd_scan_crlf(addr p[pos], total - pos)
    if pos + crlfOff >= total:
      return (StatusPartial, pos)

    # Parse hex chunk size up to ';' or CRLF
    var chunkSize = 0'i32
    var digits = 0'i32
    var hPos = pos
    let lineEnd = pos + crlfOff
    while hPos < lineEnd:
      let c = p[hPos]
      if c == uint8(';'):
        break
      var d = -1'i32
      if c >= uint8('0') and c <= uint8('9'): d = int32(c - uint8('0'))
      elif c >= uint8('a') and c <= uint8('f'): d = int32(c - uint8('a')) + 10
      elif c >= uint8('A') and c <= uint8('F'): d = int32(c - uint8('A')) + 10
      else: return (StatusError, hPos)
      chunkSize = (chunkSize shl 4) or d
      inc digits
      inc hPos
    if digits == 0:
      return (StatusError, pos)

    let eol1 = expectEol(p, lineEnd, total)
    if eol1.status != StatusOk:
      return (eol1.status, lineEnd)
    pos = eol1.consumed

    if chunkSize == 0:
      # Optional trailers until blank line
      while true:
        if pos >= total:
          return (StatusPartial, pos)
        if p[pos] == uint8('\r') or p[pos] == uint8('\n'):
          let eolT = expectEol(p, pos, total)
          if eolT.status != StatusOk:
            return (eolT.status, pos)
          return (StatusOk, eolT.consumed)
        let tAdv = simd_scan_crlf(addr p[pos], total - pos)
        if pos + tAdv >= total:
          return (StatusPartial, pos)
        let eolLine = expectEol(p, pos + tAdv, total)
        if eolLine.status != StatusOk:
          return (eolLine.status, pos)
        pos = eolLine.consumed

    if pos + chunkSize > total:
      return (StatusPartial, pos)
    for k in 0'i32 ..< chunkSize:
      decodedOut.add(p[pos + k])
    pos += chunkSize
    let eol2 = expectEol(p, pos, total)
    if eol2.status != StatusOk:
      return (eol2.status, pos)
    pos = eol2.consumed
