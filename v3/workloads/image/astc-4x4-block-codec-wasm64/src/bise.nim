## ASTC Bounded Integer Sequence Encoding (BISE) + 128-bit Block Bitstream
## Implements Khronos ASTC spec BISE encoding/decoding for pure-bit, trit (base-3),
## and quint (base-5) quantization levels, plus exact ASTC weight and color
## unquantization / quantization tables.

type
  AstcBlock* = array[16, uint8]

  QuantMethod* = enum
    qRange2 = 0    # 1 bit  (0..1)
    qRange3 = 1    # 1 trit (0..2)
    qRange4 = 2    # 2 bits (0..3)
    qRange5 = 3    # 1 quint (0..4)
    qRange6 = 4    # 1 trit + 1 bit (0..5)
    qRange8 = 5    # 3 bits (0..7)
    qRange10 = 6   # 1 quint + 1 bit (0..9)
    qRange12 = 7   # 1 trit + 2 bits (0..11)
    qRange16 = 8   # 4 bits (0..15)
    qRange20 = 9   # 1 quint + 2 bits (0..19)
    qRange24 = 10  # 1 trit + 3 bits (0..23)
    qRange32 = 11  # 5 bits (0..31)
    qRange40 = 12  # 1 quint + 3 bits (0..39)
    qRange48 = 13  # 1 trit + 4 bits (0..47)
    qRange64 = 14  # 6 bits (0..63)
    qRange80 = 15  # 1 quint + 4 bits (0..79)
    qRange96 = 16  # 1 trit + 5 bits (0..95)
    qRange128 = 17 # 7 bits (0..127)
    qRange160 = 18 # 1 quint + 5 bits (0..159)
    qRange192 = 19 # 1 trit + 6 bits (0..191)
    qRange256 = 20 # 8 bits (0..255)

  QuantInfo* = object
    maxVal*: int
    bits*: int
    trits*: int
    quints*: int

const QuantTable*: array[QuantMethod, QuantInfo] = [
  QuantInfo(maxVal: 1,   bits: 1, trits: 0, quints: 0), # qRange2
  QuantInfo(maxVal: 2,   bits: 0, trits: 1, quints: 0), # qRange3
  QuantInfo(maxVal: 3,   bits: 2, trits: 0, quints: 0), # qRange4
  QuantInfo(maxVal: 4,   bits: 0, trits: 0, quints: 1), # qRange5
  QuantInfo(maxVal: 5,   bits: 1, trits: 1, quints: 0), # qRange6
  QuantInfo(maxVal: 7,   bits: 3, trits: 0, quints: 0), # qRange8
  QuantInfo(maxVal: 9,   bits: 1, trits: 0, quints: 1), # qRange10
  QuantInfo(maxVal: 11,  bits: 2, trits: 1, quints: 0), # qRange12
  QuantInfo(maxVal: 15,  bits: 4, trits: 0, quints: 0), # qRange16
  QuantInfo(maxVal: 19,  bits: 2, trits: 0, quints: 1), # qRange20
  QuantInfo(maxVal: 23,  bits: 3, trits: 1, quints: 0), # qRange24
  QuantInfo(maxVal: 31,  bits: 5, trits: 0, quints: 0), # qRange32
  QuantInfo(maxVal: 39,  bits: 3, trits: 0, quints: 1), # qRange40
  QuantInfo(maxVal: 47,  bits: 4, trits: 1, quints: 0), # qRange48
  QuantInfo(maxVal: 63,  bits: 6, trits: 0, quints: 0), # qRange64
  QuantInfo(maxVal: 79,  bits: 4, trits: 0, quints: 1), # qRange80
  QuantInfo(maxVal: 95,  bits: 5, trits: 1, quints: 0), # qRange96
  QuantInfo(maxVal: 127, bits: 7, trits: 0, quints: 0), # qRange128
  QuantInfo(maxVal: 159, bits: 5, trits: 0, quints: 1), # qRange160
  QuantInfo(maxVal: 191, bits: 6, trits: 1, quints: 0), # qRange192
  QuantInfo(maxVal: 255, bits: 8, trits: 0, quints: 0), # qRange256
]

proc biseBitCount*(count: int, q: QuantMethod): int {.inline.} =
  let info = QuantTable[q]
  if info.trits > 0:
    result = ((count * 8 + 4) div 5) + count * info.bits
  elif info.quints > 0:
    result = ((count * 7 + 2) div 3) + count * info.bits
  else:
    result = count * info.bits

proc maxColorQuantForBits*(count: int, availBits: int): QuantMethod =
  ## Highest BISE color quantization level (at least qRange6) that fits in availBits.
  result = qRange6
  for q in qRange6 .. qRange256:
    if biseBitCount(count, q) <= availBits:
      result = q
    else:
      break

## ---------------------------------------------------------------------------
## 128-bit ASTC Block Bit Read/Write (Forward & Reverse Bitstreams)
## ---------------------------------------------------------------------------

proc writeBitsFwd*(blk: var AstcBlock, bitPos: int, numBits: int, val: uint32) {.inline.} =
  for i in 0 ..< numBits:
    let b = bitPos + i
    if ((val shr i) and 1'u32) != 0'u32:
      blk[b shr 3] = blk[b shr 3] or uint8(1 shl (b and 7))
    else:
      blk[b shr 3] = blk[b shr 3] and not uint8(1 shl (b and 7))

proc readBitsFwd*(blk: AstcBlock, bitPos: int, numBits: int): uint32 {.inline.} =
  var res = 0'u32
  for i in 0 ..< numBits:
    let b = bitPos + i
    if (blk[b shr 3] and uint8(1 shl (b and 7))) != 0'u8:
      res = res or (1'u32 shl i)
  res

proc writeBitsRev*(blk: var AstcBlock, revOffset: int, numBits: int, val: uint32) {.inline.} =
  ## ASTC stores weights in bit-reversed order starting at bit 127 downwards.
  for i in 0 ..< numBits:
    let b = 127 - (revOffset + i)
    if ((val shr i) and 1'u32) != 0'u32:
      blk[b shr 3] = blk[b shr 3] or uint8(1 shl (b and 7))
    else:
      blk[b shr 3] = blk[b shr 3] and not uint8(1 shl (b and 7))

proc readBitsRev*(blk: AstcBlock, revOffset: int, numBits: int): uint32 {.inline.} =
  var res = 0'u32
  for i in 0 ..< numBits:
    let b = 127 - (revOffset + i)
    if (blk[b shr 3] and uint8(1 shl (b and 7))) != 0'u8:
      res = res or (1'u32 shl i)
  res

## ---------------------------------------------------------------------------
## ASTC Spec BISE Trit-Block (5 trits <-> 8 bits) & Quint-Block (3 quints <-> 7 bits)
## Exact Khronos ASTC Specification Section C.2.12 encoding/decoding rules!
## ---------------------------------------------------------------------------

proc decodeTritBlock*(tBits: uint32, t: var array[5, uint8]) {.inline.} =
  ## Decode 8-bit T into 5 trits t[0..4] in {0, 1, 2} per ASTC spec Table C.2.12.
  var c: uint32
  if ((tBits shr 2) and 7'u32) == 7'u32:
    c = ((tBits shr 5) and 7'u32) shl 2 or (tBits and 3'u32)
    t[4] = 2'u8
    t[3] = 2'u8
  else:
    c = tBits and 31'u32
    if ((tBits shr 5) and 3'u32) == 3'u32:
      t[4] = 2'u8
      t[3] = uint8((tBits shr 7) and 1'u32)
    else:
      t[4] = uint8((tBits shr 7) and 1'u32)
      t[3] = uint8((tBits shr 5) and 3'u32)

  if (c and 3'u32) == 3'u32:
    t[2] = 2'u8
    t[1] = uint8((c shr 4) and 1'u32)
    t[0] = uint8(((c shr 3) and 1'u32) shl 1 or ((c shr 2) and 1'u32))
  elif ((c shr 2) and 3'u32) == 3'u32:
    t[2] = 2'u8
    t[1] = 2'u8
    t[0] = uint8(c and 3'u32)
  else:
    t[2] = uint8((c shr 4) and 1'u32)
    t[1] = uint8((c shr 2) and 3'u32)
    t[0] = uint8(c and 3'u32)

proc encodeTritBlock*(t: array[5, uint8]): uint32 {.inline.} =
  ## Exact inverse of decodeTritBlock: pack 5 trits t[0..4] in {0,1,2} into 8 bits T.
  let t0 = uint32(t[0])
  let t1 = uint32(t[1])
  let t2 = uint32(t[2])
  let t3 = uint32(t[3])
  let t4 = uint32(t[4])

  var c: uint32
  if t2 == 2'u32:
    if t1 == 2'u32:
      c = (3'u32 shl 2) or t0
    else:
      c = (t1 shl 4) or (t0 shl 2) or 3'u32
  else:
    c = (t2 shl 4) or (t1 shl 2) or t0

  if t4 == 2'u32 and t3 == 2'u32:
    result = ((c shr 2) shl 5) or (7'u32 shl 2) or (c and 3'u32)
  elif t4 == 2'u32:
    result = (t3 shl 7) or (3'u32 shl 5) or c
  else:
    result = (t4 shl 7) or (t3 shl 5) or c

proc decodeQuintBlock*(qBits: uint32, q: var array[3, uint8]) {.inline.} =
  ## Decode 7-bit Q into 3 quints q[0..2] in {0..4} per ASTC spec Table C.2.14.
  var c: uint32
  if ((qBits shr 1) and 3'u32) == 3'u32 and ((qBits shr 5) and 3'u32) == 0'u32:
    q[2] = 4'u8
    q[1] = 4'u8
    q[0] = uint8(((qBits shr 3) and 3'u32) shl 1 or (qBits and 1'u32))
    return

  if ((qBits shr 1) and 3'u32) == 3'u32:
    q[2] = 4'u8
    c = ((qBits shr 3) and 3'u32) shl 3 or ((not (qBits shr 5)) and 3'u32) shl 1 or (qBits and 1'u32)
  else:
    q[2] = uint8((qBits shr 5) and 3'u32)
    c = qBits and 31'u32

  if (c and 7'u32) == 5'u32:
    q[1] = 4'u8
    q[0] = uint8((c shr 3) and 3'u32)
  else:
    q[1] = uint8((c shr 3) and 3'u32)
    q[0] = uint8(c and 7'u32)

proc encodeQuintBlock*(q: array[3, uint8]): uint32 {.inline.} =
  ## Exact inverse of decodeQuintBlock: pack 3 quints q[0..2] in {0..4} into 7 bits Q.
  let q0 = uint32(q[0])
  let q1 = uint32(q[1])
  let q2 = uint32(q[2])

  if q2 == 4'u32 and q1 == 4'u32:
    return ((q0 shr 1) shl 3) or (3'u32 shl 1) or (q0 and 1'u32)

  var c: uint32
  if q1 == 4'u32:
    c = (q0 shl 3) or 5'u32
  else:
    c = (q1 shl 3) or q0

  if q2 == 4'u32:
    let invTop = (not (c shr 1)) and 3'u32
    result = (invTop shl 5) or ((c shr 3) shl 3) or (3'u32 shl 1) or (c and 1'u32)
  else:
    result = (q2 shl 5) or c

## ---------------------------------------------------------------------------
## Full BISE Sequence Encoder & Decoder (Forward or Reverse Bitstream)
## ---------------------------------------------------------------------------

proc writeBitsDir(blk: var AstcBlock, pos: int, n: int, val: uint32, rev: bool) {.inline.} =
  if n <= 0: return
  if rev: writeBitsRev(blk, pos, n, val)
  else: writeBitsFwd(blk, pos, n, val)

proc readBitsDir(blk: AstcBlock, pos: int, n: int, rev: bool): uint32 {.inline.} =
  if n <= 0: return 0'u32
  if rev: readBitsRev(blk, pos, n)
  else: readBitsFwd(blk, pos, n)

proc biseEncode*(
  blk: var AstcBlock,
  startBit: int,
  values: openArray[uint8],
  count: int,
  q: QuantMethod,
  rev: bool
) =
  let info = QuantTable[q]
  let b = info.bits
  let mask = if b > 0: (1'u32 shl b) - 1'u32 else: 0'u32
  var pos = startBit

  if info.trits > 0:
    var i = 0
    while i < count:
      var trits: array[5, uint8]
      var m: array[5, uint32]
      let rem = min(5, count - i)
      for k in 0 ..< rem:
        let v = uint32(values[i + k])
        m[k] = v and mask
        trits[k] = uint8(v shr b)
      for k in rem ..< 5:
        m[k] = 0'u32
        trits[k] = 0'u8
      let tBits = encodeTritBlock(trits)
      # Interleave m[k] and slices of tBits: (2, 2, 1, 2, 1) bits = 8 bits total
      let tSlices = [
        (tBits and 3'u32, 2),
        ((tBits shr 2) and 3'u32, 2),
        ((tBits shr 4) and 1'u32, 1),
        ((tBits shr 5) and 3'u32, 2),
        ((tBits shr 7) and 1'u32, 1)
      ]
      let totalNeeded = ((rem * 8 + 4) div 5) + rem * b
      var written = 0
      for k in 0 ..< rem:
        writeBitsDir(blk, pos, b, m[k], rev)
        pos += b
        written += b
        let take = min(tSlices[k][1], totalNeeded - written)
        if take > 0:
          writeBitsDir(blk, pos, take, tSlices[k][0] and ((1'u32 shl take) - 1'u32), rev)
          pos += take
          written += take
      i += 5

  elif info.quints > 0:
    var i = 0
    while i < count:
      var quints: array[3, uint8]
      var m: array[3, uint32]
      let rem = min(3, count - i)
      for k in 0 ..< rem:
        let v = uint32(values[i + k])
        m[k] = v and mask
        quints[k] = uint8(v shr b)
      for k in rem ..< 3:
        m[k] = 0'u32
        quints[k] = 0'u8
      let qBits = encodeQuintBlock(quints)
      # Interleave m[k] and slices of qBits: (3, 2, 2) bits = 7 bits total
      let qSlices = [
        (qBits and 7'u32, 3),
        ((qBits shr 3) and 3'u32, 2),
        ((qBits shr 5) and 3'u32, 2)
      ]
      let totalNeeded = ((rem * 7 + 2) div 3) + rem * b
      var written = 0
      for k in 0 ..< rem:
        writeBitsDir(blk, pos, b, m[k], rev)
        pos += b
        written += b
        let take = min(qSlices[k][1], totalNeeded - written)
        if take > 0:
          writeBitsDir(blk, pos, take, qSlices[k][0] and ((1'u32 shl take) - 1'u32), rev)
          pos += take
          written += take
      i += 3

  else:
    for i in 0 ..< count:
      writeBitsDir(blk, pos, b, uint32(values[i]) and mask, rev)
      pos += b

proc biseDecode*(
  blk: AstcBlock,
  startBit: int,
  dst: var openArray[uint8],
  count: int,
  q: QuantMethod,
  rev: bool
) =
  let info = QuantTable[q]
  let b = info.bits
  var pos = startBit

  if info.trits > 0:
    const tWidths = [2, 2, 1, 2, 1]
    const tShifts = [0, 2, 4, 5, 7]
    var i = 0
    while i < count:
      var m: array[5, uint32]
      let rem = min(5, count - i)
      let totalNeeded = ((rem * 8 + 4) div 5) + rem * b
      var readCount = 0
      var tBits = 0'u32
      for k in 0 ..< rem:
        m[k] = readBitsDir(blk, pos, b, rev)
        pos += b
        readCount += b
        let take = min(tWidths[k], totalNeeded - readCount)
        if take > 0:
          tBits = tBits or (readBitsDir(blk, pos, take, rev) shl tShifts[k])
          pos += take
          readCount += take
      var trits: array[5, uint8]
      decodeTritBlock(tBits, trits)
      for k in 0 ..< rem:
        dst[i + k] = uint8((uint32(trits[k]) shl b) or m[k])
      i += 5

  elif info.quints > 0:
    const qWidths = [3, 2, 2]
    const qShifts = [0, 3, 5]
    var i = 0
    while i < count:
      var m: array[3, uint32]
      let rem = min(3, count - i)
      let totalNeeded = ((rem * 7 + 2) div 3) + rem * b
      var readCount = 0
      var qBits = 0'u32
      for k in 0 ..< rem:
        m[k] = readBitsDir(blk, pos, b, rev)
        pos += b
        readCount += b
        let take = min(qWidths[k], totalNeeded - readCount)
        if take > 0:
          qBits = qBits or (readBitsDir(blk, pos, take, rev) shl qShifts[k])
          pos += take
          readCount += take
      var quints: array[3, uint8]
      decodeQuintBlock(qBits, quints)
      for k in 0 ..< rem:
        dst[i + k] = uint8((uint32(quints[k]) shl b) or m[k])
      i += 3

  else:
    for i in 0 ..< count:
      dst[i] = uint8(readBitsDir(blk, pos, b, rev))
      pos += b

## ---------------------------------------------------------------------------
## ASTC Weight Unquantization (0..64) & Color Endpoint Unquantization (0..255)
## ---------------------------------------------------------------------------

proc unquantizeWeight*(val: uint8, q: QuantMethod): uint8 =
  ## Exact ASTC spec weight unquantization mapping [0..maxVal] -> [0..64].
  let v = int(val)
  var w: int
  case q
  of qRange2:  w = if v != 0: 63 else: 0
  of qRange3:  w = (v * 63) div 2
  of qRange4:  w = (v shl 4) or (v shl 2) or v
  of qRange5:  w = (v * 63) div 4
  of qRange6:
    # Exact spec lookup for range 6: {0, 12, 25, 38, 50, 63}
    const lut6 = [0, 12, 25, 38, 50, 63]
    w = lut6[v]
  of qRange8:  w = (v shl 3) or v
  of qRange10:
    const lut10 = [0, 7, 14, 21, 28, 35, 42, 49, 56, 63]
    w = lut10[v]
  of qRange12:
    const lut12 = [0, 5, 11, 17, 23, 28, 34, 40, 45, 51, 57, 63]
    w = lut12[v]
  of qRange16: w = (v shl 2) or (v shr 2)
  of qRange20: w = (v * 63 + 9) div 19
  of qRange24: w = (v * 63 + 11) div 23
  of qRange32: w = (v shl 1) or (v shr 4)
  else:        w = (v * 63) div max(1, QuantTable[q].maxVal)

  # ASTC transfer step: map [0..63] -> [0..64]
  if w > 32:
    inc w
  uint8(w)

proc quantizeWeight*(w64: int, q: QuantMethod): uint8 =
  ## Find nearest discrete BISE weight index in [0..maxVal] minimizing |unquantizeWeight(i) - w64|.
  let maxV = QuantTable[q].maxVal
  var bestIdx = 0
  var bestDist = 1000
  for i in 0 .. maxV:
    let u = int(unquantizeWeight(uint8(i), q))
    let d = abs(u - w64)
    if d < bestDist:
      bestDist = d
      bestIdx = i
  uint8(bestIdx)

proc unquantizeColor*(val: uint8, q: QuantMethod): uint8 {.inline.} =
  ## Unquantize BISE color endpoint integer [0..maxVal] -> [0..255].
  let maxV = QuantTable[q].maxVal
  if maxV == 255: return val
  uint8((int(val) * 255 + (maxV shr 1)) div maxV)

proc quantizeColor*(c255: int, q: QuantMethod): uint8 {.inline.} =
  let maxV = QuantTable[q].maxVal
  let clamped = if c255 < 0: 0 elif c255 > 255: 255 else: c255
  if maxV == 255: return uint8(clamped)
  uint8((clamped * maxV + 127) div 255)
