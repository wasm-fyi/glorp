const
  Z85Alphabet* = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.-:+=^!/*?&<>()[]{}@%$#"
  Pow85*: array[5, uint32] = [52200625'u32, 614125'u32, 7225'u32, 85'u32, 1'u32]

type
  CodecStatus* = enum
    csOk = 0
    csInvalidLength = 1
    csInvalidChar = 2
    csOverflow = 3
    csMisplacedShortcut = 4
    csMissingFraming = 5

  DecodeResult* = object
    status*: CodecStatus
    bytes*: seq[uint8]

func buildZ85DecodeLut(): array[256, int8] =
  for i in 0 .. 255:
    result[i] = -1'i8
  for i in 0 ..< 85:
    result[ord(Z85Alphabet[i])] = int8(i)

const Z85DecLut = buildZ85DecodeLut()

proc b85_decode_quintuplet(chars: ptr uint8; lut: ptr int8; outVal: ptr uint32): uint32 {.importc, header: "b85_mv.h".}
proc b85_copy_bytes(dst, src: ptr uint8; n: csize_t) {.importc, header: "b85_mv.h".}

proc encodeZ85*(data: openArray[uint8]): string =
  ## Encodes a 4-byte-aligned payload using ZeroMQ Z85 (RFC 32).
  let n = data.len
  let blocks = n div 4
  result = newStringOfCap(blocks * 5 + 5)
  var i = 0
  while i + 4 <= n:
    var v = (uint32(data[i]) shl 24) or
            (uint32(data[i + 1]) shl 16) or
            (uint32(data[i + 2]) shl 8) or
            uint32(data[i + 3])
    var digits: array[5, char]
    for d in countdown(4, 0):
      let q = v div 85'u32
      let r = v - q * 85'u32
      digits[d] = Z85Alphabet[int(r)]
      v = q
    for d in 0 .. 4:
      result.add(digits[d])
    i += 4

proc decodeZ85*(text: openArray[char]): DecodeResult =
  ## Decodes Z85 text with strict 5-char quantum checks and > 2^32-1 overflow guard.
  let n = text.len
  if (n mod 5) != 0:
    return DecodeResult(status: csInvalidLength, bytes: @[])
  let blocks = n div 5
  var outBytes = newSeq[uint8](blocks * 4)
  var i = 0
  var o = 0
  var lutCopy = Z85DecLut
  while i < n:
    var v = 0'u32
    let st = b85_decode_quintuplet(cast[ptr uint8](unsafeAddr text[i]), addr lutCopy[0], addr v)
    if st != 0'u32:
      return DecodeResult(status: CodecStatus(st), bytes: @[])
    outBytes[o]     = uint8((v shr 24) and 0xFF'u32)
    outBytes[o + 1] = uint8((v shr 16) and 0xFF'u32)
    outBytes[o + 2] = uint8((v shr 8) and 0xFF'u32)
    outBytes[o + 3] = uint8(v and 0xFF'u32)
    i += 5
    o += 4
  if outBytes.len > 0:
    var mirror = newSeq[uint8](outBytes.len)
    b85_copy_bytes(addr mirror[0], addr outBytes[0], csize_t(outBytes.len))
    return DecodeResult(status: csOk, bytes: mirror)
  DecodeResult(status: csOk, bytes: outBytes)

proc encodeAscii85*(data: openArray[uint8]; framed: bool = true; useY: bool = true): string =
  ## Encodes arbitrary-length binary frames using Adobe Ascii85 with 'z'/'y' shortcuts.
  let est = (data.len * 5) div 4 + 8
  result = newStringOfCap(est)
  if framed:
    result.add('<')
    result.add('~')

  var i = 0
  let n = data.len
  var col = 0
  while i + 4 <= n:
    let v = (uint32(data[i]) shl 24) or
            (uint32(data[i + 1]) shl 16) or
            (uint32(data[i + 2]) shl 8) or
            uint32(data[i + 3])
    if v == 0'u32:
      result.add('z')
      inc col
    elif useY and v == 0x20202020'u32:
      result.add('y')
      inc col
    else:
      var rem = v
      var chars: array[5, char]
      for d in countdown(4, 0):
        let q = rem div 85'u32
        let r = rem - q * 85'u32
        chars[d] = char(33'u32 + r)
        rem = q
      for d in 0 .. 4:
        result.add(chars[d])
        inc col
    if col >= 72:
      result.add('\n')
      col = 0
    i += 4

  let tail = n - i
  if tail > 0:
    var v = 0'u32
    for k in 0 ..< tail:
      v = v or (uint32(data[i + k]) shl uint32((3 - k) * 8))
    var chars: array[5, char]
    for d in countdown(4, 0):
      let q = v div 85'u32
      let r = v - q * 85'u32
      chars[d] = char(33'u32 + r)
      v = q
    for k in 0 .. tail:
      result.add(chars[k])

  if framed:
    result.add('~')
    result.add('>')

proc isAsciiSpace(c: char): bool {.inline.} =
  c == ' ' or c == '\t' or c == '\n' or c == '\r'

proc decodeAscii85*(text: openArray[char]; requireFraming: bool = true): DecodeResult =
  ## Decodes Adobe Ascii85 with 'z'/'y' shortcuts, whitespace skipping, and > 2^32-1 overflow checks.
  var startIdx = 0
  var endIdx = text.len

  while startIdx < endIdx and isAsciiSpace(text[startIdx]):
    inc startIdx
  while endIdx > startIdx and isAsciiSpace(text[endIdx - 1]):
    dec endIdx

  if startIdx + 2 <= endIdx and text[startIdx] == '<' and text[startIdx + 1] == '~':
    startIdx += 2
    if endIdx - startIdx >= 2 and text[endIdx - 2] == '~' and text[endIdx - 1] == '>':
      endIdx -= 2
    else:
      return DecodeResult(status: csMissingFraming, bytes: @[])
  elif requireFraming:
    return DecodeResult(status: csMissingFraming, bytes: @[])

  var outBytes = newSeqOfCap[uint8](((endIdx - startIdx) * 4) div 5 + 8)
  var tupleVals: array[5, uint32]
  var count = 0

  var idx = startIdx
  while idx < endIdx:
    let c = text[idx]
    inc idx
    if isAsciiSpace(c):
      continue
    if c == 'z':
      if count != 0:
        return DecodeResult(status: csMisplacedShortcut, bytes: @[])
      outBytes.add(0'u8)
      outBytes.add(0'u8)
      outBytes.add(0'u8)
      outBytes.add(0'u8)
      continue
    if c == 'y':
      if count != 0:
        return DecodeResult(status: csMisplacedShortcut, bytes: @[])
      outBytes.add(0x20'u8)
      outBytes.add(0x20'u8)
      outBytes.add(0x20'u8)
      outBytes.add(0x20'u8)
      continue
    if c < '!' or c > 'u':
      return DecodeResult(status: csInvalidChar, bytes: @[])
    tupleVals[count] = uint32(ord(c) - 33)
    inc count
    if count == 5:
      var acc = 0'u64
      for k in 0 .. 4:
        acc += uint64(tupleVals[k]) * uint64(Pow85[k])
      if acc > 0xFFFFFFFF'u64:
        return DecodeResult(status: csOverflow, bytes: @[])
      let v = uint32(acc)
      outBytes.add(uint8((v shr 24) and 0xFF'u32))
      outBytes.add(uint8((v shr 16) and 0xFF'u32))
      outBytes.add(uint8((v shr 8) and 0xFF'u32))
      outBytes.add(uint8(v and 0xFF'u32))
      count = 0

  if count == 1:
    return DecodeResult(status: csInvalidLength, bytes: @[])
  if count > 1:
    for k in count .. 4:
      tupleVals[k] = 84'u32 # 'u' - '!' = 84
    var acc = 0'u64
    for k in 0 .. 4:
      acc += uint64(tupleVals[k]) * uint64(Pow85[k])
    if acc > 0xFFFFFFFF'u64:
      return DecodeResult(status: csOverflow, bytes: @[])
    let v = uint32(acc)
    for k in 0 ..< (count - 1):
      outBytes.add(uint8((v shr uint32((3 - k) * 8)) and 0xFF'u32))

  DecodeResult(status: csOk, bytes: outBytes)
