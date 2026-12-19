import qpack_tables
import qpack_codec

proc glorp_heap_reset() {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc fnvBytes(h: uint64; s: string): uint64 {.inline.} =
  var x = h
  for ch in s:
    x = (x xor uint64(ord(ch))) * 1099511628211'u64
  x

proc signExtendDelta(d: int16): int64 {.noinline.} =
  int64(d)

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc verifyRfc9204Vectors(trie: HuffTrie): bool =
  # RFC 9204 Appendix B.1 / B.2 style Literal & Dynamic Table + RIC wraparound check
  var encDt = initQpackDynTable(4096)
  var decDt = initQpackDynTable(4096)
  var encStream: seq[uint8] = @[]
  var decStream: seq[uint8] = @[]

  if not emitSetCapacity(encStream, encDt, 220): return false
  let idx0 = emitInsertLiteral(encStream, encDt, "custom-key", "custom-value", true)
  let idx1 = emitInsertStatic(encStream, encDt, 0, "www.example.com", true)
  let idx2 = emitDuplicate(encStream, encDt, idx0)
  if idx0 != 0 or idx1 != 1 or idx2 != 2: return false

  var encOff = 0
  if not processEncoderStream(decDt, trie, encStream, encOff): return false
  if decDt.insertCount != 3 or decDt.capacity != 220: return false
  let (okE, e2) = decDt.getAbs(2)
  if not okE or e2.name != "custom-key" or e2.val != "custom-value": return false

  # Verify RIC modular wraparound decode (MaxEntries = 4096/32 = 128, fullRange = 256)
  let encRic = encodeRIC(193, 4096)
  let (okRic, decRic) = decodeRIC(encRic, 190, 4096)
  if not okRic or decRic != 193: return false

  emitInsertCountInc(decStream, 3)
  var decOff = 0
  var sRefs: array[128, seq[int]]
  var sRics: array[128, int]
  if not processDecoderStream(encDt, decStream, decOff, sRefs, sRics): return false
  encDt.knownReceivedCount == 3

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  let trie = initHuffTrie()
  if not verifyRfc9204Vectors(trie):
    return 0xDEAD0001'u64

  const MaxCap = 8192
  const MaxBlockedStreams = 24
  var encDt = initQpackDynTable(MaxCap)
  var decDt = initQpackDynTable(MaxCap)
  var encStream: seq[uint8] = @[]
  var decStream: seq[uint8] = @[]

  var streamRefs: array[128, seq[int]]
  var streamRics: array[128, int]
  var sections: seq[EncodedSection] = @[]
  var expectedHeaders: seq[seq[HeaderField]] = @[]

  let methods = ["GET", "POST", "PUT", "DELETE"]
  let hosts = ["h3.edge.example", "api.quic.internal", "cdn.edge.example", "rpc.mesh.local"]
  let cvalues = ["max-age=604800", "no-cache", "public, max-age=31536000", "no-store"]

  var rng = 0x515041434B393230'u64
  var h = 14695981039346656037'u64

  # Phase 1: Encode 48 HTTP/3 request streams with dynamic insertions, post-base indices,
  # and duplicates. Keep all referenced entries un-evicted until decoded.
  var decStreamOff = 0
  for s in 0 ..< 48:
    let streamId = s * 4
    let r = splitmix64(rng)
    var hf: seq[HeaderField] = @[
      HeaderField(name: ":method", val: methods[s and 3], neverIndex: false),
      HeaderField(name: ":scheme", val: "https", neverIndex: false),
      HeaderField(name: ":authority", val: hosts[(s shr 1) and 3], neverIndex: false),
      HeaderField(name: ":path", val: "/api/v3/stream/" & $(1000 + (s mod 12)) & "/obj/" & $(r and 0xFF'u64), neverIndex: false),
      HeaderField(name: "cache-control", val: cvalues[s and 3], neverIndex: false),
      HeaderField(name: "accept-encoding", val: "gzip, deflate, br", neverIndex: false),
      HeaderField(name: "authorization", val: "Bearer q3_" & $(r shr 20), neverIndex: true),
      HeaderField(name: "x-quic-trace", val: "qt-" & $(s * 37 + int(r and 0x3F'u64)), neverIndex: false)
    ]
    let sec = encodeHeaderSection(encDt, encStream, streamId, hf, (s and 1) == 0)
    streamRefs[s] = sec.referencedAbs
    streamRics[s] = sec.ric
    sections.add(sec)
    expectedHeaders.add(hf)
    for b in sec.bytes: h = fnv64(h, uint64(b))

  # Phase 2: Deliver header blocks OUT OF ORDER while feeding Encoder Stream in chunks!
  # Streams arriving ahead of their Required Insert Count block and increment blocked_streams.
  var order: array[48, int]
  for i in 0 ..< 48: order[i] = i
  # Deterministic permutation creating out-of-order arrivals across windows
  for i in 0 ..< 48:
    let j = (i * 19 + 7) mod 48
    let tmp = order[i]
    order[i] = order[j]
    order[j] = tmp

  var blockedQueue: seq[int] = @[]
  var maxObservedBlocked = 0
  var decodedCount = 0
  var cancelledCount = 0
  var encCursor = 0
  let chunkStep = (encStream.len + 7) div 8

  for step in 0 ..< 8:
    let targetEnd = min(encStream.len, encCursor + chunkStep)
    if targetEnd > encCursor:
      if not processEncoderStream(decDt, trie, encStream.toOpenArray(0, targetEnd - 1), encCursor, false):
        return 0xDEAD0003'u64

    # Try unblocking previously blocked streams first
    var stillBlocked: seq[int] = @[]
    for idx in blockedQueue:
      var decHdrs: seq[HeaderField] = @[]
      var ric = 0
      let st = decodeHeaderSection(decDt, trie, sections[idx].bytes, decHdrs, ric)
      if st == dsError: return 0xDEAD0004'u64
      elif st == dsBlocked:
        stillBlocked.add(idx)
      else:
        if decHdrs.len != expectedHeaders[idx].len: return 0xDEAD0005'u64
        for k in 0 ..< decHdrs.len:
          if decHdrs[k].name != expectedHeaders[idx][k].name or
             decHdrs[k].val != expectedHeaders[idx][k].val or
             decHdrs[k].neverIndex != expectedHeaders[idx][k].neverIndex:
            return 0xDEAD0006'u64
          h = fnvBytes(h, decHdrs[k].name)
          h = fnvBytes(h, decHdrs[k].val)
        inc decodedCount
        emitSectionAck(decStream, sections[idx].streamId)
    blockedQueue = stillBlocked

    # Process 6 newly arriving out-of-order streams in this chunk window
    for k in 0 ..< 6:
      let idx = order[step * 6 + k]
      # Simulate stream cancellation on 2 specific streams
      if idx == 13 or idx == 31:
        emitStreamCancel(decStream, sections[idx].streamId)
        inc cancelledCount
        continue
      var decHdrs: seq[HeaderField] = @[]
      var ric = 0
      let st = decodeHeaderSection(decDt, trie, sections[idx].bytes, decHdrs, ric)
      if st == dsError: return 0xDEAD0007'u64
      elif st == dsBlocked:
        if blockedQueue.len < MaxBlockedStreams:
          blockedQueue.add(idx)
          if blockedQueue.len > maxObservedBlocked:
            maxObservedBlocked = blockedQueue.len
        else:
          # Would exceed blocked-stream cap: defer after flushing encoder chunk
          blockedQueue.add(idx)
      else:
        if decHdrs.len != expectedHeaders[idx].len: return 0xDEAD0008'u64
        for j in 0 ..< decHdrs.len:
          if decHdrs[j].name != expectedHeaders[idx][j].name or
             decHdrs[j].val != expectedHeaders[idx][j].val or
             decHdrs[j].neverIndex != expectedHeaders[idx][j].neverIndex:
            return 0xDEAD0009'u64
          h = fnvBytes(h, decHdrs[j].name)
          h = fnvBytes(h, decHdrs[j].val)
        inc decodedCount
        emitSectionAck(decStream, sections[idx].streamId)

  # Flush remaining encoder stream and drain all blocked streams
  if encCursor < encStream.len:
    if not processEncoderStream(decDt, trie, encStream, encCursor):
      return 0xDEAD000A'u64
  for idx in blockedQueue:
    var decHdrs: seq[HeaderField] = @[]
    var ric = 0
    let st = decodeHeaderSection(decDt, trie, sections[idx].bytes, decHdrs, ric)
    if st != dsOk: return 0xDEAD000B'u64
    if decHdrs.len != expectedHeaders[idx].len: return 0xDEAD000C'u64
    for j in 0 ..< decHdrs.len:
      if decHdrs[j].name != expectedHeaders[idx][j].name or
         decHdrs[j].val != expectedHeaders[idx][j].val:
        return 0xDEAD000D'u64
      h = fnvBytes(h, decHdrs[j].name)
      h = fnvBytes(h, decHdrs[j].val)
    inc decodedCount
    emitSectionAck(decStream, sections[idx].streamId)

  if decodedCount + cancelledCount != 48:
    return 0xDEAD000E'u64
  if not processDecoderStream(encDt, decStream, decStreamOff, streamRefs, streamRics):
    return 0xDEAD000F'u64

  h = fnv64(h, uint64(signExtendDelta(int16(maxObservedBlocked) - 7'i16)))
  h = fnv64(h, uint64(encDt.insertCount) xor (uint64(encDt.evictions) shl 16))
  h
