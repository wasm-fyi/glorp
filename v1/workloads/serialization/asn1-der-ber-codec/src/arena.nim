{.push checks: off.}

# ITU-T X.690 ASN.1 BER/DER Tag-Length-Value Arena, Constants, and Constructed Stack

const
  MaxBufBytes* = 32768
  MaxNodes* = 2048
  MaxStackDepth* = 64
  MaxOidArcs* = 32
  MaxSetElems* = 64

  # Tag classes (bits 7..6 of identifier octet)
  ClassUniversal* = 0'u8
  ClassApplication* = 1'u8
  ClassContext* = 2'u8
  ClassPrivate* = 3'u8

  # Universal ASN.1 tag numbers
  TagBoolean* = 1'u32
  TagInteger* = 2'u32
  TagBitString* = 3'u32
  TagOctetString* = 4'u32
  TagNull* = 5'u32
  TagOid* = 6'u32
  TagUtf8String* = 12'u32
  TagSequence* = 16'u32
  TagSet* = 17'u32
  TagPrintableString* = 19'u32
  TagIa5String* = 22'u32
  TagUtcTime* = 23'u32
  TagGeneralizedTime* = 24'u32

  # Validation / decode status codes
  ErrOk* = 0'i32
  ErrTruncated* = 1'i32
  ErrNonMinimalTag* = 2'i32
  ErrTagOverflow* = 3'i32
  ErrIndefiniteInDer* = 4'i32
  ErrNonMinimalLength* = 5'i32
  ErrLengthOverflow* = 6'i32
  ErrUnexpectedEoc* = 7'i32
  ErrMissingEoc* = 8'i32
  ErrBadConstructed* = 9'i32
  ErrNonCanonicalBool* = 10'i32
  ErrNonCanonicalInt* = 11'i32
  ErrBadBitString* = 12'i32
  ErrBadNullLength* = 13'i32
  ErrBadOid* = 14'i32
  ErrBadTime* = 15'i32
  ErrBadStringCharset* = 16'i32
  ErrUnsortedSet* = 17'i32
  ErrDepthExceeded* = 18'i32
  ErrArenaFull* = 19'i32
  ErrTrailingBytes* = 20'i32
  ErrPrimitiveIndefinite* = 21'i32

  # Node diagnostic flags
  FlagIndefinite* = 1'u16
  FlagHighTag* = 2'u16
  FlagLongLen* = 4'u16
  FlagSetSorted* = 8'u16

type
  Asn1Node* = object
    tagClass*: uint8
    constructed*: uint8
    flags*: uint16
    tagNum*: uint32
    tlvOff*: int32      # Start offset of tag byte in input buffer
    tlvLen*: int32      # Total encoded TLV bytes (including EOC if indefinite)
    valOff*: int32      # Start offset of content octets
    valLen*: int32      # Content length (excluding EOC if indefinite)
    parent*: int32
    firstChild*: int32
    lastChild*: int32
    nextSib*: int32
    depth*: int32

  ByteBuf* = object
    data*: array[MaxBufBytes, uint8]
    len*: int32

  TlvArena* = object
    nodes*: array[MaxNodes, Asn1Node]
    count*: int32

  StackFrame* = object
    tagClass*: uint8
    constructed*: uint8
    tagNum*: uint32
    contentStart*: int32  # Offset in staging buffer where content begins
    isSetOf*: bool

  TlvEncoder* = object
    buf*: ByteBuf
    frames*: array[MaxStackDepth, StackFrame]
    sp*: int32
    err*: int32

proc reset*(b: var ByteBuf) {.inline.} =
  b.len = 0

proc pushByte*(b: var ByteBuf, v: uint8): bool {.inline.} =
  if b.len >= MaxBufBytes: return false
  b.data[b.len] = v
  b.len += 1
  true

proc pushSlice*(b: var ByteBuf, src: openArray[uint8], off, n: int32): bool =
  if b.len + n > MaxBufBytes: return false
  for i in 0 ..< n:
    b.data[b.len + i] = src[off + i]
  b.len += n
  true

proc reset*(a: var TlvArena) {.inline.} =
  a.count = 0

proc allocNode*(a: var TlvArena, parent: int32, depth: int32): int32 =
  if a.count >= MaxNodes: return -1
  let id = a.count
  a.count += 1
  a.nodes[id].tagClass = 0
  a.nodes[id].constructed = 0
  a.nodes[id].flags = 0
  a.nodes[id].tagNum = 0
  a.nodes[id].tlvOff = 0
  a.nodes[id].tlvLen = 0
  a.nodes[id].valOff = 0
  a.nodes[id].valLen = 0
  a.nodes[id].parent = parent
  a.nodes[id].firstChild = -1
  a.nodes[id].lastChild = -1
  a.nodes[id].nextSib = -1
  a.nodes[id].depth = depth
  if parent >= 0:
    let prevLast = a.nodes[parent].lastChild
    if prevLast < 0:
      a.nodes[parent].firstChild = id
      a.nodes[parent].lastChild = id
    else:
      a.nodes[prevLast].nextSib = id
      a.nodes[parent].lastChild = id
  id

proc reset*(enc: var TlvEncoder) {.inline.} =
  enc.buf.len = 0
  enc.sp = 0
  enc.err = ErrOk

proc mix64*(acc, v: uint64): uint64 {.inline.} =
  var x = (acc xor v) + 0x9e3779b97f4a7c15'u64
  x = (x xor (x shr 30)) * 0xbf58476d1ce4e5b9'u64
  x = (x xor (x shr 27)) * 0x94d049bb133111eb'u64
  x xor (x shr 31)

proc fnv64Slice*(buf: openArray[uint8], off, n: int32): uint64 =
  var h = 0xcbf29ce484222325'u64
  for i in 0 ..< n:
    h = (h xor uint64(buf[off + i])) * 0x100000001b3'u64
  h

proc bytesEqual*(a: openArray[uint8], aOff: int32, b: openArray[uint8], bOff: int32, n: int32): bool =
  for i in 0 ..< n:
    if a[aOff + i] != b[bOff + i]:
      return false
  true

proc compareLex*(buf: openArray[uint8], aOff, aLen, bOff, bLen: int32): int32 =
  let m = if aLen < bLen: aLen else: bLen
  for i in 0 ..< m:
    let av = buf[aOff + i]
    let bv = buf[bOff + i]
    if av < bv: return -1
    if av > bv: return 1
  if aLen < bLen: return -1
  if aLen > bLen: return 1
  0
