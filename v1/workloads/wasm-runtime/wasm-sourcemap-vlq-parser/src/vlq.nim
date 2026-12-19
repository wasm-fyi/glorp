{.push checks: off.}

const
  VlqBaseShift* = 5
  VlqBase* = 1 shl VlqBaseShift
  VlqBaseMask* = VlqBase - 1
  VlqContinuationBit* = VlqBase

proc encodeB64Digit*(d: int32): uint8 {.inline.} =
  if d < 26: return uint8('A') + uint8(d)
  if d < 52: return uint8('a') + uint8(d - 26)
  if d < 62: return uint8('0') + uint8(d - 52)
  if d == 62: return uint8('+')
  return uint8('/')

proc b64Digit*(ch: uint8): int32 {.inline.} =
  if ch >= uint8('A') and ch <= uint8('Z'):
    return int32(ch - uint8('A'))
  if ch >= uint8('a') and ch <= uint8('z'):
    return int32(ch - uint8('a')) + 26
  if ch >= uint8('0') and ch <= uint8('9'):
    return int32(ch - uint8('0')) + 52
  if ch == uint8('+'):
    return 62
  if ch == uint8('/'):
    return 63
  return -1

proc decodeVlq*(buf: ptr UncheckedArray[uint8], pos: var int32, endPos: int32, outVal: var int32): bool =
  var res: uint32 = 0
  var shift: uint32 = 0
  var steps: int32 = 0

  while pos < endPos and steps < 7:
    let digit = b64Digit(buf[pos])
    if digit < 0:
      return false
    inc pos
    inc steps
    let cont = (digit and VlqContinuationBit) != 0
    let valBits = uint32(digit and VlqBaseMask)
    res = res or (valBits shl shift)
    shift += uint32(VlqBaseShift)
    if not cont:
      let isNeg = (res and 1'u32) == 1'u32
      let mag = int32(res shr 1)
      outVal = if isNeg: -mag else: mag
      return true

  return false

proc encodeVlq*(val: int32, buf: ptr UncheckedArray[uint8], pos: var int32, cap: int32): bool =
  var vlq: uint32 = if val < 0: (uint32(-val) shl 1) or 1'u32 else: (uint32(val) shl 1)
  while true:
    if pos >= cap:
      return false
    var digit = int32(vlq and uint32(VlqBaseMask))
    vlq = vlq shr uint32(VlqBaseShift)
    if vlq > 0'u32:
      digit = digit or VlqContinuationBit
    buf[pos] = encodeB64Digit(digit)
    inc pos
    if vlq == 0'u32:
      break
  return true
