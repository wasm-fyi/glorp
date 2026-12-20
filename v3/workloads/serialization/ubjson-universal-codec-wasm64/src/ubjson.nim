{.push checks: off.}

type
  UbKind* = enum
    ukNull
    ukBool
    ukInt
    ukFloat32
    ukFloat64
    ukChar
    ukString
    ukArray
    ukObject

const
  MK_NULL*    = uint8('Z')
  MK_NOOP*    = uint8('N')
  MK_TRUE*    = uint8('T')
  MK_FALSE*   = uint8('F')
  MK_INT8*    = uint8('i')
  MK_UINT8*   = uint8('U')
  MK_INT16*   = uint8('I')
  MK_INT32*   = uint8('l')
  MK_INT64*   = uint8('L')
  MK_FLOAT32* = uint8('d')
  MK_FLOAT64* = uint8('D')
  MK_CHAR*    = uint8('C')
  MK_STRING*  = uint8('S')
  MK_ARR_BEG* = uint8('[')
  MK_ARR_END* = uint8(']')
  MK_OBJ_BEG* = uint8('{')
  MK_OBJ_END* = uint8('}')
  MK_TYPE*    = uint8('$')
  MK_COUNT*   = uint8('#')

  MAX_NODES*     = 1024
  MAX_LINKS*     = 2048
  MAX_STR_POOL*  = 16384
  MAX_WIRE_SIZE* = 32768

type
  UbNode* = object
    kind*: UbKind
    boolVal*: bool
    intVal*: int64
    f32Val*: float32
    f64Val*: float64
    charVal*: uint8
    strOff*: int32
    strLen*: int32
    firstChild*: int32
    childCount*: int32

  UbLink* = object
    keyOff*: int32
    keyLen*: int32
    nodeIdx*: int32
    nextIdx*: int32

  UbArena* = object
    nodes*: array[MAX_NODES, UbNode]
    nodeCount*: int32
    links*: array[MAX_LINKS, UbLink]
    linkCount*: int32
    strPool*: array[MAX_STR_POOL, uint8]
    strUsed*: int32

  UbStream* = object
    buf*: array[MAX_WIRE_SIZE, uint8]
    pos*: int32
    len*: int32
    err*: bool

  UbEncodeStats* = object
    typedArrays*: int32
    typedObjects*: int32
    elementsPacked*: int32
    markerBytesSaved*: int32

proc reset*(a: var UbArena) =
  a.nodeCount = 0
  a.linkCount = 0
  a.strUsed = 0

proc internStr*(a: var UbArena, s: openArray[char]): tuple[off: int32, len: int32] =
  let n = int32(s.len)
  if a.strUsed + n > MAX_STR_POOL:
    return (0'i32, 0'i32)
  let off = a.strUsed
  for i in 0 ..< int(n):
    a.strPool[int(off) + i] = uint8(s[i])
  a.strUsed += n
  (off, n)

proc internCStr*(a: var UbArena, s: cstring): tuple[off: int32, len: int32] =
  var n = 0'i32
  while s[n] != '\0':
    inc n
  if a.strUsed + n > MAX_STR_POOL:
    return (0'i32, 0'i32)
  let off = a.strUsed
  for i in 0 ..< int(n):
    a.strPool[int(off) + i] = uint8(s[i])
  a.strUsed += n
  (off, n)

proc newNode(a: var UbArena, k: UbKind): int32 =
  if a.nodeCount >= MAX_NODES:
    return -1'i32
  let idx = a.nodeCount
  inc a.nodeCount
  a.nodes[idx].kind = k
  a.nodes[idx].boolVal = false
  a.nodes[idx].intVal = 0
  a.nodes[idx].f32Val = 0.0'f32
  a.nodes[idx].f64Val = 0.0'f64
  a.nodes[idx].charVal = 0
  a.nodes[idx].strOff = 0
  a.nodes[idx].strLen = 0
  a.nodes[idx].firstChild = -1
  a.nodes[idx].childCount = 0
  idx

proc makeNull*(a: var UbArena): int32 = a.newNode(ukNull)
proc makeBool*(a: var UbArena, b: bool): int32 =
  let idx = a.newNode(ukBool)
  if idx >= 0: a.nodes[idx].boolVal = b
  idx
proc makeInt*(a: var UbArena, v: int64): int32 =
  let idx = a.newNode(ukInt)
  if idx >= 0: a.nodes[idx].intVal = v
  idx
proc makeFloat32*(a: var UbArena, v: float32): int32 =
  let idx = a.newNode(ukFloat32)
  if idx >= 0: a.nodes[idx].f32Val = v
  idx
proc makeFloat64*(a: var UbArena, v: float64): int32 =
  let idx = a.newNode(ukFloat64)
  if idx >= 0: a.nodes[idx].f64Val = v
  idx
proc makeChar*(a: var UbArena, c: uint8): int32 =
  let idx = a.newNode(ukChar)
  if idx >= 0: a.nodes[idx].charVal = c
  idx
proc makeString*(a: var UbArena, s: cstring): int32 =
  let idx = a.newNode(ukString)
  if idx >= 0:
    let span = a.internCStr(s)
    a.nodes[idx].strOff = span.off
    a.nodes[idx].strLen = span.len
  idx
proc makeStringSlice*(a: var UbArena, s: openArray[char]): int32 =
  let idx = a.newNode(ukString)
  if idx >= 0:
    let span = a.internStr(s)
    a.nodes[idx].strOff = span.off
    a.nodes[idx].strLen = span.len
  idx
proc makeArray*(a: var UbArena): int32 = a.newNode(ukArray)
proc makeObject*(a: var UbArena): int32 = a.newNode(ukObject)

proc appendItem*(a: var UbArena, arrIdx, elemIdx: int32) =
  if arrIdx < 0 or elemIdx < 0 or a.linkCount >= MAX_LINKS: return
  let lIdx = a.linkCount
  inc a.linkCount
  a.links[lIdx].keyOff = 0
  a.links[lIdx].keyLen = 0
  a.links[lIdx].nodeIdx = elemIdx
  a.links[lIdx].nextIdx = -1
  if a.nodes[arrIdx].firstChild < 0:
    a.nodes[arrIdx].firstChild = lIdx
  else:
    var cur = a.nodes[arrIdx].firstChild
    while a.links[cur].nextIdx >= 0:
      cur = a.links[cur].nextIdx
    a.links[cur].nextIdx = lIdx
  inc a.nodes[arrIdx].childCount

proc putFieldSpan*(a: var UbArena, objIdx: int32, keyOff, keyLen, valIdx: int32) =
  if objIdx < 0 or valIdx < 0 or a.linkCount >= MAX_LINKS: return
  let lIdx = a.linkCount
  inc a.linkCount
  a.links[lIdx].keyOff = keyOff
  a.links[lIdx].keyLen = keyLen
  a.links[lIdx].nodeIdx = valIdx
  a.links[lIdx].nextIdx = -1
  if a.nodes[objIdx].firstChild < 0:
    a.nodes[objIdx].firstChild = lIdx
  else:
    var cur = a.nodes[objIdx].firstChild
    while a.links[cur].nextIdx >= 0:
      cur = a.links[cur].nextIdx
    a.links[cur].nextIdx = lIdx
  inc a.nodes[objIdx].childCount

proc putField*(a: var UbArena, objIdx: int32, key: cstring, valIdx: int32) =
  let span = a.internCStr(key)
  a.putFieldSpan(objIdx, span.off, span.len, valIdx)

proc initWrite*(s: var UbStream) =
  s.pos = 0
  s.len = 0
  s.err = false

proc initRead*(s: var UbStream, length: int32) =
  s.pos = 0
  s.len = length
  s.err = false

proc writeByte(s: var UbStream, b: uint8) {.inline.} =
  if s.pos < MAX_WIRE_SIZE:
    s.buf[s.pos] = b
    inc s.pos
    s.len = s.pos
  else:
    s.err = true

proc writeBe16(s: var UbStream, v: uint16) {.inline.} =
  s.writeByte(uint8((v shr 8) and 0xff'u16))
  s.writeByte(uint8(v and 0xff'u16))

proc writeBe32(s: var UbStream, v: uint32) {.inline.} =
  s.writeByte(uint8((v shr 24) and 0xff'u32))
  s.writeByte(uint8((v shr 16) and 0xff'u32))
  s.writeByte(uint8((v shr 8) and 0xff'u32))
  s.writeByte(uint8(v and 0xff'u32))

proc writeBe64(s: var UbStream, v: uint64) {.inline.} =
  s.writeBe32(uint32((v shr 32) and 0xffffffff'u64))
  s.writeBe32(uint32(v and 0xffffffff'u64))

proc selectIntMarker*(v: int64): uint8 =
  if v >= 0 and v <= 255: return MK_UINT8
  if v >= -128 and v <= 127: return MK_INT8
  if v >= -32768 and v <= 32767: return MK_INT16
  if v >= -2147483648'i64 and v <= 2147483647'i64: return MK_INT32
  MK_INT64

proc writeIntPayload(s: var UbStream, marker: uint8, v: int64) =
  case marker
  of MK_UINT8: s.writeByte(uint8(v and 0xff))
  of MK_INT8: s.writeByte(uint8(int8(v)))
  of MK_INT16: s.writeBe16(uint16(int16(v)))
  of MK_INT32: s.writeBe32(uint32(int32(v)))
  of MK_INT64: s.writeBe64(cast[uint64](v))
  else: s.err = true

proc writeIntCompact(s: var UbStream, v: int64) =
  let m = selectIntMarker(v)
  s.writeByte(m)
  s.writeIntPayload(m, v)

proc writeStrRaw(s: var UbStream, a: UbArena, off, length: int32) =
  s.writeIntCompact(int64(length))
  for i in 0 ..< int(length):
    s.writeByte(a.strPool[int(off) + i])

proc writePayloadForMarker(s: var UbStream, a: UbArena, nodeIdx: int32, marker: uint8) =
  let n = addr a.nodes[nodeIdx]
  case marker
  of MK_NULL, MK_TRUE, MK_FALSE:
    discard
  of MK_UINT8, MK_INT8, MK_INT16, MK_INT32, MK_INT64:
    s.writeIntPayload(marker, n.intVal)
  of MK_FLOAT32:
    s.writeBe32(cast[uint32](n.f32Val))
  of MK_FLOAT64:
    s.writeBe64(cast[uint64](n.f64Val))
  of MK_CHAR:
    s.writeByte(n.charVal)
  of MK_STRING:
    s.writeStrRaw(a, n.strOff, n.strLen)
  else:
    s.err = true

proc detectHomogeneousMarker(a: UbArena, firstLink: int32, count: int32): uint8 =
  if count < 2 or firstLink < 0:
    return 0'u8
  let firstNode = a.nodes[a.links[firstLink].nodeIdx]
  case firstNode.kind
  of ukInt:
    var minV = firstNode.intVal
    var maxV = firstNode.intVal
    var cur = a.links[firstLink].nextIdx
    while cur >= 0:
      let nd = a.nodes[a.links[cur].nodeIdx]
      if nd.kind != ukInt: return 0'u8
      if nd.intVal < minV: minV = nd.intVal
      if nd.intVal > maxV: maxV = nd.intVal
      cur = a.links[cur].nextIdx
    if minV >= 0 and maxV <= 255: return MK_UINT8
    if minV >= -128 and maxV <= 127: return MK_INT8
    if minV >= -32768 and maxV <= 32767: return MK_INT16
    if minV >= -2147483648'i64 and maxV <= 2147483647'i64: return MK_INT32
    return MK_INT64
  of ukFloat32:
    var cur = a.links[firstLink].nextIdx
    while cur >= 0:
      if a.nodes[a.links[cur].nodeIdx].kind != ukFloat32: return 0'u8
      cur = a.links[cur].nextIdx
    return MK_FLOAT32
  of ukFloat64:
    var cur = a.links[firstLink].nextIdx
    while cur >= 0:
      if a.nodes[a.links[cur].nodeIdx].kind != ukFloat64: return 0'u8
      cur = a.links[cur].nextIdx
    return MK_FLOAT64
  of ukChar:
    var cur = a.links[firstLink].nextIdx
    while cur >= 0:
      if a.nodes[a.links[cur].nodeIdx].kind != ukChar: return 0'u8
      cur = a.links[cur].nextIdx
    return MK_CHAR
  of ukString:
    var cur = a.links[firstLink].nextIdx
    while cur >= 0:
      if a.nodes[a.links[cur].nodeIdx].kind != ukString: return 0'u8
      cur = a.links[cur].nextIdx
    return MK_STRING
  else:
    return 0'u8

proc encodeNode*(s: var UbStream, a: UbArena, nodeIdx: int32, useTyped: bool, stats: var UbEncodeStats) =
  let n = addr a.nodes[nodeIdx]
  case n.kind
  of ukNull:
    s.writeByte(MK_NULL)
  of ukBool:
    s.writeByte(if n.boolVal: MK_TRUE else: MK_FALSE)
  of ukInt:
    s.writeIntCompact(n.intVal)
  of ukFloat32:
    s.writeByte(MK_FLOAT32)
    s.writeBe32(cast[uint32](n.f32Val))
  of ukFloat64:
    s.writeByte(MK_FLOAT64)
    s.writeBe64(cast[uint64](n.f64Val))
  of ukChar:
    s.writeByte(MK_CHAR)
    s.writeByte(n.charVal)
  of ukString:
    s.writeByte(MK_STRING)
    s.writeStrRaw(a, n.strOff, n.strLen)
  of ukArray:
    s.writeByte(MK_ARR_BEG)
    let homo = if useTyped: detectHomogeneousMarker(a, n.firstChild, n.childCount) else: 0'u8
    if homo != 0'u8:
      s.writeByte(MK_TYPE)
      s.writeByte(homo)
      s.writeByte(MK_COUNT)
      s.writeIntCompact(int64(n.childCount))
      inc stats.typedArrays
      stats.elementsPacked += n.childCount
      stats.markerBytesSaved += (n.childCount - 1)
      var cur = n.firstChild
      while cur >= 0:
        s.writePayloadForMarker(a, a.links[cur].nodeIdx, homo)
        cur = a.links[cur].nextIdx
    else:
      var cur = n.firstChild
      while cur >= 0:
        s.encodeNode(a, a.links[cur].nodeIdx, useTyped, stats)
        cur = a.links[cur].nextIdx
      s.writeByte(MK_ARR_END)
  of ukObject:
    s.writeByte(MK_OBJ_BEG)
    let homo = if useTyped: detectHomogeneousMarker(a, n.firstChild, n.childCount) else: 0'u8
    if homo != 0'u8:
      s.writeByte(MK_TYPE)
      s.writeByte(homo)
      s.writeByte(MK_COUNT)
      s.writeIntCompact(int64(n.childCount))
      inc stats.typedObjects
      stats.elementsPacked += n.childCount
      stats.markerBytesSaved += (n.childCount - 1)
      var cur = n.firstChild
      while cur >= 0:
        s.writeStrRaw(a, a.links[cur].keyOff, a.links[cur].keyLen)
        s.writePayloadForMarker(a, a.links[cur].nodeIdx, homo)
        cur = a.links[cur].nextIdx
    else:
      var cur = n.firstChild
      while cur >= 0:
        s.writeStrRaw(a, a.links[cur].keyOff, a.links[cur].keyLen)
        s.encodeNode(a, a.links[cur].nodeIdx, useTyped, stats)
        cur = a.links[cur].nextIdx
      s.writeByte(MK_OBJ_END)

proc readByte(s: var UbStream): uint8 {.inline.} =
  if s.pos < s.len:
    let b = s.buf[s.pos]
    inc s.pos
    return b
  s.err = true
  0'u8

proc peekByte(s: UbStream): uint8 {.inline.} =
  if s.pos < s.len:
    return s.buf[s.pos]
  0'u8

proc skipNoops(s: var UbStream) {.inline.} =
  while s.pos < s.len and s.buf[s.pos] == MK_NOOP:
    inc s.pos

proc readBe16(s: var UbStream): uint16 {.inline.} =
  let b0 = uint16(s.readByte())
  let b1 = uint16(s.readByte())
  (b0 shl 8) or b1

proc readBe32(s: var UbStream): uint32 {.inline.} =
  let b0 = uint32(s.readByte())
  let b1 = uint32(s.readByte())
  let b2 = uint32(s.readByte())
  let b3 = uint32(s.readByte())
  (b0 shl 24) or (b1 shl 16) or (b2 shl 8) or b3

proc readBe64(s: var UbStream): uint64 {.inline.} =
  let hi = uint64(s.readBe32())
  let lo = uint64(s.readBe32())
  (hi shl 32) or lo

proc readIntByMarker(s: var UbStream, marker: uint8): int64 =
  case marker
  of MK_UINT8: int64(s.readByte())
  of MK_INT8: int64(cast[int8](s.readByte()))
  of MK_INT16: int64(cast[int16](s.readBe16()))
  of MK_INT32: int64(cast[int32](s.readBe32()))
  of MK_INT64: cast[int64](s.readBe64())
  else:
    s.err = true
    0'i64

proc readIntScalar(s: var UbStream): int64 =
  s.skipNoops()
  let m = s.readByte()
  s.readIntByMarker(m)

proc readStringSpan(s: var UbStream, a: var UbArena): tuple[off: int32, len: int32] =
  let n = int32(s.readIntScalar())
  if n < 0 or s.pos + n > s.len or a.strUsed + n > MAX_STR_POOL:
    s.err = true
    return (0'i32, 0'i32)
  let off = a.strUsed
  for i in 0 ..< int(n):
    a.strPool[int(off) + i] = s.readByte()
  a.strUsed += n
  (off, n)

proc decodeWithMarker(s: var UbStream, a: var UbArena, marker: uint8): int32
proc decodeNode*(s: var UbStream, a: var UbArena): int32

proc decodeWithMarker(s: var UbStream, a: var UbArena, marker: uint8): int32 =
  case marker
  of MK_NULL:
    return a.makeNull()
  of MK_TRUE:
    return a.makeBool(true)
  of MK_FALSE:
    return a.makeBool(false)
  of MK_UINT8, MK_INT8, MK_INT16, MK_INT32, MK_INT64:
    return a.makeInt(s.readIntByMarker(marker))
  of MK_FLOAT32:
    return a.makeFloat32(cast[float32](s.readBe32()))
  of MK_FLOAT64:
    return a.makeFloat64(cast[float64](s.readBe64()))
  of MK_CHAR:
    return a.makeChar(s.readByte())
  of MK_STRING:
    let span = s.readStringSpan(a)
    let idx = a.newNode(ukString)
    if idx >= 0:
      a.nodes[idx].strOff = span.off
      a.nodes[idx].strLen = span.len
    return idx
  of MK_ARR_BEG:
    let arrIdx = a.makeArray()
    var elemType = 0'u8
    var hasCount = false
    var count = 0'i32
    s.skipNoops()
    if s.peekByte() == MK_TYPE:
      discard s.readByte()
      elemType = s.readByte()
    if s.peekByte() == MK_COUNT:
      discard s.readByte()
      hasCount = true
      count = int32(s.readIntScalar())
    if hasCount:
      for _ in 0 ..< int(count):
        let elem =
          if elemType != 0'u8: s.decodeWithMarker(a, elemType)
          else: s.decodeNode(a)
        a.appendItem(arrIdx, elem)
    else:
      while not s.err and s.pos < s.len:
        s.skipNoops()
        if s.peekByte() == MK_ARR_END:
          discard s.readByte()
          break
        let elem = s.decodeNode(a)
        a.appendItem(arrIdx, elem)
    return arrIdx
  of MK_OBJ_BEG:
    let objIdx = a.makeObject()
    var valType = 0'u8
    var hasCount = false
    var count = 0'i32
    s.skipNoops()
    if s.peekByte() == MK_TYPE:
      discard s.readByte()
      valType = s.readByte()
    if s.peekByte() == MK_COUNT:
      discard s.readByte()
      hasCount = true
      count = int32(s.readIntScalar())
    if hasCount:
      for _ in 0 ..< int(count):
        let kSpan = s.readStringSpan(a)
        let val =
          if valType != 0'u8: s.decodeWithMarker(a, valType)
          else: s.decodeNode(a)
        a.putFieldSpan(objIdx, kSpan.off, kSpan.len, val)
    else:
      while not s.err and s.pos < s.len:
        s.skipNoops()
        if s.peekByte() == MK_OBJ_END:
          discard s.readByte()
          break
        let kSpan = s.readStringSpan(a)
        let val = s.decodeNode(a)
        a.putFieldSpan(objIdx, kSpan.off, kSpan.len, val)
    return objIdx
  else:
    s.err = true
    return -1'i32

proc decodeNode*(s: var UbStream, a: var UbArena): int32 =
  s.skipNoops()
  let m = s.readByte()
  s.decodeWithMarker(a, m)

proc spansEqual(a: UbArena, offA, lenA: int32, b: UbArena, offB, lenB: int32): bool =
  if lenA != lenB: return false
  for i in 0 ..< int(lenA):
    if a.strPool[int(offA) + i] != b.strPool[int(offB) + i]:
      return false
  true

proc nodesEqual*(a: UbArena, idxA: int32, b: UbArena, idxB: int32): bool =
  if idxA < 0 or idxB < 0: return false
  let na = addr a.nodes[idxA]
  let nb = addr b.nodes[idxB]
  if na.kind != nb.kind: return false
  case na.kind
  of ukNull: true
  of ukBool: na.boolVal == nb.boolVal
  of ukInt: na.intVal == nb.intVal
  of ukFloat32: cast[uint32](na.f32Val) == cast[uint32](nb.f32Val)
  of ukFloat64: cast[uint64](na.f64Val) == cast[uint64](nb.f64Val)
  of ukChar: na.charVal == nb.charVal
  of ukString: spansEqual(a, na.strOff, na.strLen, b, nb.strOff, nb.strLen)
  of ukArray:
    if na.childCount != nb.childCount: return false
    var ca = na.firstChild
    var cb = nb.firstChild
    while ca >= 0 and cb >= 0:
      if not nodesEqual(a, a.links[ca].nodeIdx, b, b.links[cb].nodeIdx):
        return false
      ca = a.links[ca].nextIdx
      cb = b.links[cb].nextIdx
    ca < 0 and cb < 0
  of ukObject:
    if na.childCount != nb.childCount: return false
    var ca = na.firstChild
    var cb = nb.firstChild
    while ca >= 0 and cb >= 0:
      if not spansEqual(a, a.links[ca].keyOff, a.links[ca].keyLen, b, b.links[cb].keyOff, b.links[cb].keyLen):
        return false
      if not nodesEqual(a, a.links[ca].nodeIdx, b, b.links[cb].nodeIdx):
        return false
      ca = a.links[ca].nextIdx
      cb = b.links[cb].nextIdx
    ca < 0 and cb < 0

{.pop.}
