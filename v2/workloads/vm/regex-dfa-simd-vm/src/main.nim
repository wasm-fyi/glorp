import dfa_compiler

proc simdClassifyChunk16(
  inp: ptr uint8,
  loLut: ptr uint8,
  hiLut: ptr uint8,
  outClasses: ptr uint8,
  bgClassBit: uint8
): uint32 {.importc: "simd_classify_chunk16", cdecl.}

type
  PostMatchHook = proc(matchLen: int, endPos: int): uint64 {.cdecl.}

proc hookSpanWeighted(matchLen, endPos: int): uint64 {.cdecl.} =
  uint64(matchLen * 131 + (endPos and 255))

proc hookEntropyMix(matchLen, endPos: int): uint64 {.cdecl.} =
  uint64(matchLen * 37) xor uint64(endPos * 17)

var
  gHooks: array[2, PostMatchHook]
  gLogBuf: array[4096, uint8]
  gClassBuf: array[4096, uint8]
  gLoLut: array[16, uint8]
  gHiLut: array[16, uint8]
  gDfa: DfaTable

proc synthLogCorpus() =
  var entries: array[4, cstring]
  entries[0] = "192.168.10.42 GET /api/v2/orders/98412 trace=a1f4c9-8b3d 12ms "
  entries[1] = "10.0.4.19 POST /api/v1/users/5512 trace=9c02e1-44af 108ms "
  entries[2] = "203.0.113.77 GET /healthz trace=00ff11-22ee 3ms "
  entries[3] = "172.16.8.101 PUT /api/v3/ledger/77301 trace=dead99-beef 45ms "
  var pos = 0
  var idx = 0
  while pos < len(gLogBuf):
    let s = entries[idx and 3]
    var k = 0
    while s[k] != '\0' and pos < len(gLogBuf):
      gLogBuf[pos] = uint8(s[k])
      inc pos
      inc k
    inc idx

proc runDfaSimdScan(dfa: DfaTable, bufLen: int, hookIdx: int): uint64 =
  # Classify all 16-byte chunks into equivalence classes using simd128 i8x16.swizzle
  var chunk = 0
  var nonBgMaskAcc = 0'u64
  while chunk + 16 <= bufLen:
    let m = simdClassifyChunk16(
      addr gLogBuf[chunk],
      addr gLoLut[0],
      addr gHiLut[0],
      addr gClassBuf[chunk],
      1'u8
    )
    nonBgMaskAcc = (nonBgMaskAcc shl 3) xor uint64(m)
    chunk += 16

  # Step compiled DFA over equivalence-class stream (restart on miss)
  var state = dfa.startState
  var matchStart = 0
  var matches = 0'u64
  var transitions = 0'u64
  var hookSum = 0'u64
  let hook = gHooks[hookIdx and 1]

  var i = 0
  while i < bufLen:
    let cls = int(gClassBuf[i])
    let next = dfa.trans[state * NumClasses + cls]
    inc transitions
    if next < 0:
      if state != dfa.startState:
        state = dfa.startState
        # Re-evaluate current position from start state
        let retry = dfa.trans[state * NumClasses + cls]
        if retry >= 0:
          matchStart = i
          state = int(retry)
          if (dfa.acceptMask and (1'u64 shl state)) != 0:
            inc matches
            hookSum += hook(i - matchStart + 1, i)
        else:
          matchStart = i + 1
      else:
        matchStart = i + 1
    else:
      if state == dfa.startState:
        matchStart = i
      state = int(next)
      if (dfa.acceptMask and (1'u64 shl state)) != 0:
        inc matches
        hookSum += hook(i - matchStart + 1, i)
    inc i

  result = (matches * 0x9e3779b97f4a7c15'u64) xor transitions xor hookSum xor nonBgMaskAcc

proc benchmark*(): uint64 {.exportc.} =
  gHooks[0] = hookSpanWeighted
  gHooks[1] = hookEntropyMix
  synthLogCorpus()
  buildNibbleLuts(gLoLut, gHiLut)

  var patterns: array[4, cstring]
  patterns[0] = "D+.&D+&.&D+&.&D+&"
  patterns[1] = "/A+&/&W+&/&A+&/&D+&"
  patterns[2] = "HD|+-&HD|+&"
  patterns[3] = "D+L+&"

  var h = 14695981039346656037'u64
  for idx in 0 ..< 4:
    compilePostfixRegex(patterns[idx], gDfa)
    let r = runDfaSimdScan(gDfa, len(gLogBuf), idx)
    h = h xor r
    h = h * 1099511628211'u64
  return h
