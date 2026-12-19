import qpack_tables

const DynRingCap* = 256

type
  HeaderField* = object
    name*: string
    val*: string
    neverIndex*: bool

  DynEntry* = object
    name*: string
    val*: string
    size*: int
    refCount*: int

  QpackDynTable* = object
    ring*: array[DynRingCap, DynEntry]
    insertCount*: int
    droppedCount*: int
    knownReceivedCount*: int
    curSize*: int
    capacity*: int
    maxCapacity*: int
    evictions*: int

proc initQpackDynTable*(maxCap: int): QpackDynTable =
  result.maxCapacity = maxCap
  result.capacity = maxCap

proc entrySize*(name, val: string): int {.inline.} =
  name.len + val.len + 32

proc canEvictOldest*(dt: QpackDynTable): bool {.inline.} =
  if dt.insertCount == dt.droppedCount:
    return false
  let slot = dt.droppedCount and (DynRingCap - 1)
  dt.ring[slot].refCount == 0

proc evictOne*(dt: var QpackDynTable): bool =
  if not dt.canEvictOldest():
    return false
  let slot = dt.droppedCount and (DynRingCap - 1)
  dt.curSize -= dt.ring[slot].size
  dt.ring[slot] = DynEntry()
  inc dt.droppedCount
  inc dt.evictions
  true

proc setCapacity*(dt: var QpackDynTable; newCap: int): bool =
  if newCap > dt.maxCapacity:
    return false
  while dt.curSize > newCap:
    if not dt.evictOne():
      return false
  dt.capacity = newCap
  true

proc insert*(dt: var QpackDynTable; name, val: string): int =
  let esize = entrySize(name, val)
  if esize > dt.capacity:
    return -1
  while dt.curSize + esize > dt.capacity or (dt.insertCount - dt.droppedCount) >= DynRingCap:
    if not dt.evictOne():
      return -1
  let absIdx = dt.insertCount
  let slot = absIdx and (DynRingCap - 1)
  dt.ring[slot] = DynEntry(name: name, val: val, size: esize, refCount: 0)
  dt.curSize += esize
  inc dt.insertCount
  absIdx

proc getAbs*(dt: QpackDynTable; absIdx: int): (bool, DynEntry) =
  if absIdx < dt.droppedCount or absIdx >= dt.insertCount:
    return (false, DynEntry())
  (true, dt.ring[absIdx and (DynRingCap - 1)])

proc addRef*(dt: var QpackDynTable; absIdx: int) =
  if absIdx >= dt.droppedCount and absIdx < dt.insertCount:
    inc dt.ring[absIdx and (DynRingCap - 1)].refCount

proc releaseRef*(dt: var QpackDynTable; absIdx: int) =
  if absIdx >= dt.droppedCount and absIdx < dt.insertCount:
    let slot = absIdx and (DynRingCap - 1)
    if dt.ring[slot].refCount > 0:
      dec dt.ring[slot].refCount

proc encodeInt*(dst: var seq[uint8]; val: int; prefixBits: int; prefixMask: uint8) =
  let maxPrefix = (1 shl prefixBits) - 1
  if val < maxPrefix:
    dst.add(prefixMask or uint8(val))
    return
  dst.add(prefixMask or uint8(maxPrefix))
  var v = val - maxPrefix
  while v >= 128:
    dst.add(uint8((v and 0x7F) or 0x80))
    v = v shr 7
  dst.add(uint8(v))

proc decodeInt*(src: openArray[uint8]; off: var int; prefixBits: int): (bool, int) =
  if off >= src.len:
    return (false, 0)
  let mask = (1 shl prefixBits) - 1
  var val = int(src[off]) and mask
  inc off
  if val < mask:
    return (true, val)
  var m = 0
  while off < src.len:
    let b = src[off]
    inc off
    val += int(b and 0x7F'u8) shl m
    if (b and 0x80'u8) == 0'u8:
      return (true, val)
    m += 7
    if m > 28:
      return (false, 0)
  (false, 0)

proc encodeString*(dst: var seq[uint8]; s: string; prefixBits: int; baseMask: uint8; useHuff: bool) =
  let hlen = if useHuff: huffEncodedLen(s) else: s.len + 1
  if useHuff and hlen < s.len:
    let hbit = uint8(1 shl prefixBits)
    encodeInt(dst, hlen, prefixBits, baseMask or hbit)
    let enc = huffEncode(s)
    for b in enc: dst.add(b)
  else:
    encodeInt(dst, s.len, prefixBits, baseMask)
    for ch in s: dst.add(uint8(ord(ch)))

proc decodeString*(t: HuffTrie; src: openArray[uint8]; off: var int; prefixBits: int): (bool, string) =
  if off >= src.len:
    return (false, "")
  let hbit = uint8(1 shl prefixBits)
  let isHuff = (src[off] and hbit) != 0'u8
  let (okLen, slen) = decodeInt(src, off, prefixBits)
  if not okLen or off + slen > src.len:
    return (false, "")
  if isHuff:
    let (okH, decS) = huffDecode(t, src.toOpenArray(off, off + slen - 1))
    if not okH: return (false, "")
    off += slen
    return (true, decS)
  else:
    var s = newString(slen)
    if slen > 0:
      copyMem(addr s[0], unsafeAddr src[off], slen)
    off += slen
    return (true, s)

# Encoder Instructions (RFC 9204 Section 4.3)
proc emitSetCapacity*(encStream: var seq[uint8]; dt: var QpackDynTable; cap: int): bool =
  if not dt.setCapacity(cap): return false
  encodeInt(encStream, cap, 5, 0x20'u8)
  true

proc emitInsertStatic*(encStream: var seq[uint8]; dt: var QpackDynTable; staticIdx: int; val: string; useHuff: bool): int =
  encodeInt(encStream, staticIdx, 6, 0xC0'u8) # 1 (insert) + 1 (static T=1)
  encodeString(encStream, val, 7, 0x00'u8, useHuff)
  dt.insert(QpackStaticTable[staticIdx].name, val)

proc emitInsertLiteral*(encStream: var seq[uint8]; dt: var QpackDynTable; name, val: string; useHuff: bool): int =
  encodeString(encStream, name, 5, 0x40'u8, useHuff) # 01 H xxxxx
  encodeString(encStream, val, 7, 0x00'u8, useHuff)
  dt.insert(name, val)

proc emitDuplicate*(encStream: var seq[uint8]; dt: var QpackDynTable; absIdx: int): int =
  if absIdx < dt.droppedCount or absIdx >= dt.insertCount:
    return -1
  let relIdx = dt.insertCount - 1 - absIdx
  let (ok, ent) = dt.getAbs(absIdx)
  if not ok: return -1
  encodeInt(encStream, relIdx, 5, 0x00'u8)
  dt.insert(ent.name, ent.val)

proc processEncoderStream*(decDt: var QpackDynTable; trie: HuffTrie; stream: openArray[uint8]; upTo: var int; isFinal: bool = true): bool =
  while upTo < stream.len:
    let instStart = upTo
    let b = stream[upTo]
    if (b and 0x80'u8) != 0'u8:
      # Insert With Name Reference: 1 T xxxxxx
      let isStatic = (b and 0x40'u8) != 0'u8
      let (okIdx, idx) = decodeInt(stream, upTo, 6)
      if not okIdx:
        if not isFinal: upTo = instStart; return true
        return false
      let (okVal, val) = decodeString(trie, stream, upTo, 7)
      if not okVal:
        if not isFinal: upTo = instStart; return true
        return false
      var name = ""
      if isStatic:
        if idx >= QpackStaticTable.len: return false
        name = QpackStaticTable[idx].name
      else:
        let absIdx = decDt.insertCount - 1 - idx
        let (okE, ent) = decDt.getAbs(absIdx)
        if not okE: return false
        name = ent.name
      if decDt.insert(name, val) < 0: return false
    elif (b and 0xC0'u8) == 0x40'u8:
      # Insert With Literal Name: 01 H xxxxx
      let (okN, name) = decodeString(trie, stream, upTo, 5)
      if not okN:
        if not isFinal: upTo = instStart; return true
        return false
      let (okV, val) = decodeString(trie, stream, upTo, 7)
      if not okV:
        if not isFinal: upTo = instStart; return true
        return false
      if decDt.insert(name, val) < 0: return false
    elif (b and 0xE0'u8) == 0x20'u8:
      # Set Dynamic Table Capacity: 001 xxxxx
      let (okC, cap) = decodeInt(stream, upTo, 5)
      if not okC:
        if not isFinal: upTo = instStart; return true
        return false
      if not decDt.setCapacity(cap): return false
    else:
      # Duplicate: 000 xxxxx
      let (okD, relIdx) = decodeInt(stream, upTo, 5)
      if not okD:
        if not isFinal: upTo = instStart; return true
        return false
      let absIdx = decDt.insertCount - 1 - relIdx
      let (okE, ent) = decDt.getAbs(absIdx)
      if not okE or decDt.insert(ent.name, ent.val) < 0: return false
  true

# Required Insert Count encoding/decoding (RFC 9204 Section 4.5.1.1)
proc encodeRIC*(ric, maxTableCap: int): int =
  if ric == 0: return 0
  let maxEntries = maxTableCap div 32
  (ric mod (2 * maxEntries)) + 1

proc decodeRIC*(encRic, totalInserts, maxTableCap: int): (bool, int) =
  if encRic == 0: return (true, 0)
  let maxEntries = maxTableCap div 32
  if maxEntries == 0: return (false, 0)
  let fullRange = 2 * maxEntries
  if encRic > fullRange: return (false, 0)
  let maxValue = totalInserts + maxEntries
  let maxWrapped = (maxValue div fullRange) * fullRange
  var ric = maxWrapped + encRic - 1
  if ric > maxValue:
    if ric <= fullRange: return (false, 0)
    ric -= fullRange
  if ric == 0: return (false, 0)
  (true, ric)

type EncodedSection* = object
  streamId*: int
  ric*: int
  referencedAbs*: seq[int]
  bytes*: seq[uint8]

proc encodeHeaderSection*(
  encDt: var QpackDynTable;
  encStream: var seq[uint8];
  streamId: int;
  headers: openArray[HeaderField];
  useHuff: bool
): EncodedSection =
  result.streamId = streamId
  let base = encDt.insertCount
  var ric = 0
  var body: seq[uint8] = @[]

  for hf in headers:
    # 1. Exact static match
    var foundStaticExact = -1
    var foundStaticName = -1
    for i in 0 ..< QpackStaticTable.len:
      if QpackStaticTable[i].name == hf.name:
        if foundStaticName < 0: foundStaticName = i
        if QpackStaticTable[i].val == hf.val:
          foundStaticExact = i
          break

    if foundStaticExact >= 0 and not hf.neverIndex:
      encodeInt(body, foundStaticExact, 6, 0xC0'u8) # Indexed static: 11xxxxxx
      continue

    # 2. Exact dynamic match (can reference pre-base or post-base)
    var foundDynExact = -1
    var foundDynName = -1
    for absIdx in countdown(encDt.insertCount - 1, encDt.droppedCount):
      let (okE, ent) = encDt.getAbs(absIdx)
      if okE and ent.name == hf.name:
        if foundDynName < 0: foundDynName = absIdx
        if ent.val == hf.val:
          foundDynExact = absIdx
          break

    if foundDynExact >= 0 and not hf.neverIndex:
      encDt.addRef(foundDynExact)
      result.referencedAbs.add(foundDynExact)
      if foundDynExact + 1 > ric: ric = foundDynExact + 1
      if foundDynExact < base:
        let relIdx = base - 1 - foundDynExact
        encodeInt(body, relIdx, 6, 0x80'u8) # Indexed dynamic relative: 10xxxxxx
      else:
        let postIdx = foundDynExact - base
        encodeInt(body, postIdx, 4, 0x10'u8) # Indexed post-base: 0001xxxx
      continue

    # 3. Insert into dynamic table if indexable and not sensitive, then reference post-base!
    if not hf.neverIndex and entrySize(hf.name, hf.val) <= encDt.capacity:
      var inserted = -1
      if foundStaticName >= 0:
        inserted = emitInsertStatic(encStream, encDt, foundStaticName, hf.val, useHuff)
      else:
        inserted = emitInsertLiteral(encStream, encDt, hf.name, hf.val, useHuff)
      if inserted >= 0:
        encDt.addRef(inserted)
        result.referencedAbs.add(inserted)
        if inserted + 1 > ric: ric = inserted + 1
        let postIdx = inserted - base
        encodeInt(body, postIdx, 4, 0x10'u8) # Indexed post-base: 0001xxxx
        continue

    # 4. Literal fallback (never-indexed or too large)
    let nFlag = if hf.neverIndex: 0x20'u8 else: 0x00'u8
    let nFlagPost = if hf.neverIndex: 0x08'u8 else: 0x00'u8
    if foundStaticName >= 0:
      encodeInt(body, foundStaticName, 4, 0x50'u8 or nFlag) # 01NTxxxx (T=1)
      encodeString(body, hf.val, 7, 0x00'u8, useHuff)
    elif foundDynName >= 0:
      encDt.addRef(foundDynName)
      result.referencedAbs.add(foundDynName)
      if foundDynName + 1 > ric: ric = foundDynName + 1
      if foundDynName < base:
        let relIdx = base - 1 - foundDynName
        encodeInt(body, relIdx, 4, 0x40'u8 or nFlag) # 01NTxxxx (T=0)
        encodeString(body, hf.val, 7, 0x00'u8, useHuff)
      else:
        let postIdx = foundDynName - base
        encodeInt(body, postIdx, 3, 0x00'u8 or nFlagPost) # 0000Nxxx
        encodeString(body, hf.val, 7, 0x00'u8, useHuff)
    else:
      encodeString(body, hf.name, 3, (if hf.neverIndex: 0x30'u8 else: 0x20'u8), useHuff) # 001NHxxx
      encodeString(body, hf.val, 7, 0x00'u8, useHuff)

  result.ric = ric
  var hdr: seq[uint8] = @[]
  let encRic = encodeRIC(ric, encDt.maxCapacity)
  encodeInt(hdr, encRic, 8, 0x00'u8)
  if base >= ric:
    encodeInt(hdr, base - ric, 7, 0x00'u8)
  else:
    encodeInt(hdr, ric - base - 1, 7, 0x80'u8)
  for b in body: hdr.add(b)
  result.bytes = hdr

type DecodeStatus* = enum
  dsOk
  dsBlocked
  dsError

proc decodeHeaderSection*(
  decDt: QpackDynTable;
  trie: HuffTrie;
  bytes: openArray[uint8];
  outHeaders: var seq[HeaderField];
  outRic: var int
): DecodeStatus =
  var off = 0
  let (okRicRaw, encRic) = decodeInt(bytes, off, 8)
  if not okRicRaw: return dsError
  let (okRic, ric) = decodeRIC(encRic, decDt.insertCount, decDt.maxCapacity)
  if not okRic: return dsError
  if off >= bytes.len: return dsError
  let signBit = (bytes[off] and 0x80'u8) != 0'u8
  let (okDb, deltaBase) = decodeInt(bytes, off, 7)
  if not okDb: return dsError
  let base = if not signBit: ric + deltaBase else: ric - deltaBase - 1
  if base < 0: return dsError
  outRic = ric

  if ric > decDt.insertCount:
    return dsBlocked

  outHeaders.setLen(0)
  while off < bytes.len:
    let b = bytes[off]
    if (b and 0x80'u8) != 0'u8:
      # Indexed Field Line: 1 T xxxxxx
      let isStatic = (b and 0x40'u8) != 0'u8
      let (okIdx, idx) = decodeInt(bytes, off, 6)
      if not okIdx: return dsError
      if isStatic:
        if idx >= QpackStaticTable.len: return dsError
        outHeaders.add(HeaderField(name: QpackStaticTable[idx].name, val: QpackStaticTable[idx].val, neverIndex: false))
      else:
        let absIdx = base - 1 - idx
        let (okE, ent) = decDt.getAbs(absIdx)
        if not okE: return dsError
        outHeaders.add(HeaderField(name: ent.name, val: ent.val, neverIndex: false))
    elif (b and 0xF0'u8) == 0x10'u8:
      # Indexed Field Line With Post-Base Index: 0001 xxxx
      let (okIdx, postIdx) = decodeInt(bytes, off, 4)
      if not okIdx: return dsError
      let absIdx = base + postIdx
      let (okE, ent) = decDt.getAbs(absIdx)
      if not okE: return dsError
      outHeaders.add(HeaderField(name: ent.name, val: ent.val, neverIndex: false))
    elif (b and 0xC0'u8) == 0x40'u8:
      # Literal Field Line With Name Reference: 01 N T xxxx
      let neverIdx = (b and 0x20'u8) != 0'u8
      let isStatic = (b and 0x10'u8) != 0'u8
      let (okIdx, idx) = decodeInt(bytes, off, 4)
      if not okIdx: return dsError
      let (okV, val) = decodeString(trie, bytes, off, 7)
      if not okV: return dsError
      if isStatic:
        if idx >= QpackStaticTable.len: return dsError
        outHeaders.add(HeaderField(name: QpackStaticTable[idx].name, val: val, neverIndex: neverIdx))
      else:
        let absIdx = base - 1 - idx
        let (okE, ent) = decDt.getAbs(absIdx)
        if not okE: return dsError
        outHeaders.add(HeaderField(name: ent.name, val: val, neverIndex: neverIdx))
    elif (b and 0xF0'u8) == 0x00'u8:
      # Literal Field Line With Post-Base Name Reference: 0000 N xxx
      let neverIdx = (b and 0x08'u8) != 0'u8
      let (okIdx, postIdx) = decodeInt(bytes, off, 3)
      if not okIdx: return dsError
      let (okV, val) = decodeString(trie, bytes, off, 7)
      if not okV: return dsError
      let absIdx = base + postIdx
      let (okE, ent) = decDt.getAbs(absIdx)
      if not okE: return dsError
      outHeaders.add(HeaderField(name: ent.name, val: val, neverIndex: neverIdx))
    else:
      # Literal Field Line With Literal Name: 001 N H xxx
      let neverIdx = (b and 0x10'u8) != 0'u8
      let (okN, name) = decodeString(trie, bytes, off, 3)
      let (okV, val) = decodeString(trie, bytes, off, 7)
      if not okN or not okV: return dsError
      outHeaders.add(HeaderField(name: name, val: val, neverIndex: neverIdx))
  dsOk

# Decoder Stream Instructions (RFC 9204 Section 4.4)
proc emitSectionAck*(decStream: var seq[uint8]; streamId: int) =
  encodeInt(decStream, streamId, 7, 0x80'u8)

proc emitStreamCancel*(decStream: var seq[uint8]; streamId: int) =
  encodeInt(decStream, streamId, 6, 0x40'u8)

proc emitInsertCountInc*(decStream: var seq[uint8]; incAmt: int) =
  encodeInt(decStream, incAmt, 6, 0x00'u8)

proc processDecoderStream*(
  encDt: var QpackDynTable;
  decStream: openArray[uint8];
  upTo: var int;
  streamRefs: var array[128, seq[int]];
  streamRics: var array[128, int]
): bool =
  while upTo < decStream.len:
    let b = decStream[upTo]
    if (b and 0x80'u8) != 0'u8:
      let (okId, sid) = decodeInt(decStream, upTo, 7)
      if not okId: return false
      let slot = sid shr 2
      if slot >= 0 and slot < 128:
        for absIdx in streamRefs[slot]:
          encDt.releaseRef(absIdx)
        streamRefs[slot].setLen(0)
        if streamRics[slot] > encDt.knownReceivedCount:
          encDt.knownReceivedCount = streamRics[slot]
    elif (b and 0xC0'u8) == 0x40'u8:
      let (okId, sid) = decodeInt(decStream, upTo, 6)
      if not okId: return false
      let slot = sid shr 2
      if slot >= 0 and slot < 128:
        for absIdx in streamRefs[slot]:
          encDt.releaseRef(absIdx)
        streamRefs[slot].setLen(0)
    else:
      let (okInc, incAmt) = decodeInt(decStream, upTo, 6)
      if not okInc: return false
      encDt.knownReceivedCount += incAmt
  true
