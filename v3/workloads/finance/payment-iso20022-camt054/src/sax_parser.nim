## Streaming SAX-style ISO 20022 camt.054 Parser with Wasm 3.0 Exception Recovery

import iban

proc saxScanDelimTail(buf: ptr uint8; pos: int32; len: int32; target: uint8): int32 {.importc: "sax_scan_delim_tail", header: "camt_tail.h".}
proc watThrowMalformed(errCode: int32; pos: int32) {.importc: "wat_throw_malformed", header: "camt_tail.h", noreturn.}
proc watGuardedParseNtry*(ctx: pointer): int32 {.importc: "wat_guarded_parse_ntry", header: "camt_tail.h".}

const
  ErrTagMismatch*   = 1'i32
  ErrInvalidAmount* = 2'i32
  ErrStackOverflow* = 3'i32
  ErrTruncatedTag*  = 4'i32

  MaxSaxDepth = 16

type
  CamtSummary* = object
    entriesParsed*: uint32
    entriesRecovered*: uint32
    validIbans*: uint32
    invalidIbans*: uint32
    creditCount*: uint32
    debitCount*: uint32
    netCentsByCcy*: array[4, int64] # 0=EUR, 1=USD, 2=GBP, 3=CHF
    grossCentsByCcy*: array[4, int64]
    errTagMismatch*: uint32
    errInvalidAmt*: uint32
    errTruncated*: uint32
    entryDigest*: uint64

  ParserCtx* = object
    xmlPtr*: ptr uint8
    xmlLen*: int32
    pos*: int32
    depth*: int32
    tagStack*: array[MaxSaxDepth, string]
    inNtry*: bool
    curAmtCents*: int64
    curCcyIdx*: int
    curIsCredit*: bool
    curIbanValid*: bool
    curHasIban*: bool
    summary*: CamtSummary

proc ccyToIdx(s: string): int =
  if s == "EUR": return 0
  if s == "USD": return 1
  if s == "GBP": return 2
  if s == "CHF": return 3
  0

proc parseAmountCents(s: string; pos: int32): int64 =
  if s.len == 0:
    watThrowMalformed(ErrInvalidAmount, pos)
  var whole: int64 = 0
  var frac: int64 = 0
  var fracDigits = 0
  var seenDot = false
  for ch in s:
    if ch == '.':
      if seenDot:
        watThrowMalformed(ErrInvalidAmount, pos)
      seenDot = true
    elif ch >= '0' and ch <= '9':
      let d = int64(ord(ch) - ord('0'))
      if not seenDot:
        whole = whole * 10 + d
      elif fracDigits < 2:
        frac = frac * 10 + d
        fracDigits += 1
    else:
      watThrowMalformed(ErrInvalidAmount, pos)
  if fracDigits == 1: frac *= 10
  whole * 100 + frac

proc sliceString(buf: ptr uint8; a, b: int32): string =
  let n = int(b - a)
  if n <= 0:
    return ""
  result = newString(n)
  let p = cast[ptr UncheckedArray[uint8]](buf)
  for i in 0 ..< n:
    result[i] = char(p[int(a) + i])

proc extractCcyAttr(tagBody: string): string =
  for i in 0 .. (tagBody.len - 8):
    if tagBody[i] == 'C' and tagBody[i + 1] == 'c' and tagBody[i + 2] == 'y' and
       tagBody[i + 3] == '=' and tagBody[i + 4] == '"':
      return tagBody[i + 5 ..< i + 8]
  "EUR"

proc findSubstring(buf: ptr uint8; startPos, totalLen: int32; needle: string): int32 =
  let p = cast[ptr UncheckedArray[uint8]](buf)
  let nlen = int32(needle.len)
  var i = startPos
  while i + nlen <= totalLen:
    var ok = true
    for j in 0 ..< int(nlen):
      if char(p[int(i) + j]) != needle[j]:
        ok = false
        break
    if ok:
      return i
    i += 1
  -1

proc nimParseNtryStep*(ctxPtr: pointer): int32 {.exportc: "nim_parse_ntry_step", cdecl.} =
  ## Parses XML tokens until one complete <Ntry>...</Ntry> finishes or EOF is reached.
  ## Throws typed Wasm 3.0 exceptions via `watThrowMalformed` on structural/value errors.
  let ctx = cast[ptr ParserCtx](ctxPtr)
  while ctx.pos < ctx.xmlLen:
    let lt = saxScanDelimTail(ctx.xmlPtr, ctx.pos, ctx.xmlLen, uint8('<'))
    if lt < 0:
      ctx.pos = ctx.xmlLen
      return 0'i32

    # Capture text node between ctx.pos and lt if inside a leaf tag
    if lt > ctx.pos and ctx.depth > 0:
      let topTag = ctx.tagStack[ctx.depth - 1]
      if ctx.inNtry:
        if topTag == "Amt":
          let txt = sliceString(ctx.xmlPtr, ctx.pos, lt)
          ctx.curAmtCents = parseAmountCents(txt, ctx.pos)
        elif topTag == "CdtDbtInd":
          let txt = sliceString(ctx.xmlPtr, ctx.pos, lt)
          ctx.curIsCredit = (txt == "CRDT")
        elif topTag == "IBAN":
          let txt = sliceString(ctx.xmlPtr, ctx.pos, lt)
          ctx.curHasIban = true
          ctx.curIbanValid = validateIban(txt)

    let gt = saxScanDelimTail(ctx.xmlPtr, lt + 1, ctx.xmlLen, uint8('>'))
    if gt < 0:
      watThrowMalformed(ErrTruncatedTag, lt)

    ctx.pos = gt + 1
    let body = sliceString(ctx.xmlPtr, lt + 1, gt)
    if body.len == 0:
      watThrowMalformed(ErrTruncatedTag, lt)

    # Skip XML processing instruction
    if body[0] == '?':
      continue

    if body[0] == '/':
      let closeName = body[1 ..< body.len]
      if ctx.depth <= 0 or ctx.tagStack[ctx.depth - 1] != closeName:
        watThrowMalformed(ErrTagMismatch, lt)
      ctx.depth -= 1
      if closeName == "Ntry" and ctx.inNtry:
        ctx.inNtry = false
        ctx.summary.entriesParsed += 1'u32
        if ctx.curIsCredit:
          ctx.summary.creditCount += 1'u32
          ctx.summary.netCentsByCcy[ctx.curCcyIdx] += ctx.curAmtCents
        else:
          ctx.summary.debitCount += 1'u32
          ctx.summary.netCentsByCcy[ctx.curCcyIdx] -= ctx.curAmtCents
        ctx.summary.grossCentsByCcy[ctx.curCcyIdx] += ctx.curAmtCents
        if ctx.curHasIban:
          if ctx.curIbanValid: ctx.summary.validIbans += 1'u32
          else: ctx.summary.invalidIbans += 1'u32
        ctx.summary.entryDigest = (ctx.summary.entryDigest * 1099511628211'u64) xor
          uint64(ctx.curAmtCents) xor (uint64(ctx.curCcyIdx) shl 48) xor
          (if ctx.curIsCredit: 0x100'u64 else: 0x200'u64)
        return 1'i32
    else:
      # Opening tag (strip attributes if any)
      let sp = body.find(' ')
      let tagName = if sp >= 0: body[0 ..< sp] else: body
      if tagName == "Ntry":
        if ctx.inNtry:
          # Previous <Ntry> was never closed! Throw exception to recover & sync
          ctx.pos = lt
          watThrowMalformed(ErrTagMismatch, lt)
        ctx.inNtry = true
        ctx.curAmtCents = 0
        ctx.curCcyIdx = 0
        ctx.curIsCredit = true
        ctx.curIbanValid = false
        ctx.curHasIban = false
      elif tagName == "Amt" and ctx.inNtry:
        ctx.curCcyIdx = ccyToIdx(extractCcyAttr(body))

      if ctx.depth >= MaxSaxDepth:
        watThrowMalformed(ErrStackOverflow, lt)
      ctx.tagStack[ctx.depth] = tagName
      ctx.depth += 1

  0'i32

proc nimRecoverNtry*(ctxPtr: pointer; errCode: int32; errPos: int32): int32 {.exportc: "nim_recover_ntry", cdecl.} =
  ## Exception recovery handler called from `try_table` in `camt_exn.wat`:
  ## records structured diagnostic, resets SAX stack back to <Ntfctn>, and seeks to next <Ntry>.
  let ctx = cast[ptr ParserCtx](ctxPtr)
  ctx.summary.entriesRecovered += 1'u32
  case errCode
  of ErrTagMismatch:   ctx.summary.errTagMismatch += 1'u32
  of ErrInvalidAmount: ctx.summary.errInvalidAmt += 1'u32
  else:                ctx.summary.errTruncated += 1'u32

  ctx.inNtry = false
  # Unwind SAX stack back to Ntfctn if present
  var newDepth = 0'i32
  for d in 0 ..< int(ctx.depth):
    if ctx.tagStack[d] == "Ntfctn":
      newDepth = int32(d + 1)
      break
  ctx.depth = newDepth

  let searchFrom = if ctx.pos > errPos: ctx.pos else: errPos + 1
  let nextNtry = findSubstring(ctx.xmlPtr, searchFrom, ctx.xmlLen, "<Ntry>")
  if nextNtry >= 0:
    ctx.pos = nextNtry
    return 1'i32

  let endNtfctn = findSubstring(ctx.xmlPtr, searchFrom, ctx.xmlLen, "</Ntfctn>")
  if endNtfctn >= 0:
    ctx.pos = endNtfctn
    return 1'i32

  ctx.pos = ctx.xmlLen
  0'i32

proc parseCamtStream*(xml: string): CamtSummary =
  var ctx = ParserCtx(
    xmlPtr: cast[ptr uint8](unsafeAddr xml[0]),
    xmlLen: int32(xml.len),
    pos: 0,
    depth: 0,
    inNtry: false,
    summary: CamtSummary(entryDigest: 14695981039346656037'u64)
  )
  while true:
    let st = watGuardedParseNtry(addr ctx)
    if st <= 0:
      break
  ctx.summary
