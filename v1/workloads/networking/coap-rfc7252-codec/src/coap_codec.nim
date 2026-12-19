{.push checks: off.}

const
  COAP_VERSION* = 1'u8

  OPT_IF_MATCH* = 1'u16
  OPT_URI_HOST* = 3'u16
  OPT_ETAG* = 4'u16
  OPT_OBSERVE* = 6'u16
  OPT_URI_PORT* = 7'u16
  OPT_LOCATION_PATH* = 8'u16
  OPT_URI_PATH* = 11'u16
  OPT_CONTENT_FORMAT* = 12'u16
  OPT_MAX_AGE* = 14'u16
  OPT_URI_QUERY* = 15'u16
  OPT_ACCEPT* = 17'u16
  OPT_BLOCK2* = 23'u16
  OPT_BLOCK1* = 27'u16
  OPT_SIZE2* = 28'u16
  OPT_SIZE1* = 60'u16
  OPT_CUSTOM_DIAG* = 2050'u16 # exercises 2-byte extended delta (+269)

type
  CoapType* = enum
    coapCon = 0
    coapNon = 1
    coapAck = 2
    coapRst = 3

  CoapOption* = object
    number*: uint16
    value*: seq[uint8]

  CoapPacket* = object
    msgType*: CoapType
    code*: uint8          # (class << 5) | detail
    msgId*: uint16
    token*: seq[uint8]    # 0..8 bytes
    options*: seq[CoapOption]
    payload*: seq[uint8]

  CoapBlockOpt* = object
    num*: uint32
    more*: bool
    szx*: uint8           # 0..6 -> block size 16..1024

proc mix64*(hIn, x: uint64): uint64 {.inline.} =
  var h = hIn xor x
  h *= 0x100000001b3'u64
  h = h xor (h shr 33)
  h *= 0xff51afd7ed558ccd'u64
  h xor (h shr 33)

proc mixBytes*(hIn: uint64, data: openArray[uint8]): uint64 =
  var h = hIn
  for b in data:
    h = (h xor uint64(b)) * 1099511628211'u64
  h

proc makeCode*(cls, detail: uint8): uint8 {.inline.} =
  ((cls and 0x07'u8) shl 5) or (detail and 0x1F'u8)

proc encodeUintOpt*(val: uint32): seq[uint8] =
  if val == 0'u32:
    @[]
  elif val <= 0xFF'u32:
    @[uint8(val)]
  elif val <= 0xFFFF'u32:
    @[uint8(val shr 8), uint8(val and 0xFF'u32)]
  elif val <= 0xFFFFFF'u32:
    @[uint8(val shr 16), uint8((val shr 8) and 0xFF'u32), uint8(val and 0xFF'u32)]
  else:
    @[uint8(val shr 24), uint8((val shr 16) and 0xFF'u32), uint8((val shr 8) and 0xFF'u32), uint8(val and 0xFF'u32)]

proc decodeUintOpt*(data: openArray[uint8]): uint32 =
  var v = 0'u32
  for b in data:
    v = (v shl 8) or uint32(b)
  v

proc encodeBlockOpt*(blk: CoapBlockOpt): seq[uint8] =
  let raw = (blk.num shl 4) or (if blk.more: 0x08'u32 else: 0'u32) or uint32(blk.szx and 0x07'u8)
  if raw == 0'u32:
    @[0'u8]
  else:
    encodeUintOpt(raw)

proc decodeBlockOpt*(data: openArray[uint8], blk: var CoapBlockOpt): bool =
  if data.len == 0 or data.len > 3:
    return false
  let raw = decodeUintOpt(data)
  blk.szx = uint8(raw and 0x07'u32)
  if blk.szx > 6'u8:
    return false
  blk.more = (raw and 0x08'u32) != 0'u32
  blk.num = raw shr 4
  true

proc blockByteSize*(szx: uint8): int {.inline.} =
  16 shl int(szx)

proc encodeExtNibble(val: int, nibble: var uint8, ext: var array[2, uint8], extLen: var int) =
  if val < 13:
    nibble = uint8(val)
    extLen = 0
  elif val < 269:
    nibble = 13'u8
    ext[0] = uint8(val - 13)
    extLen = 1
  else:
    nibble = 14'u8
    let adj = val - 269
    ext[0] = uint8(adj shr 8)
    ext[1] = uint8(adj and 0xFF)
    extLen = 2

proc encodeCoapPacket*(pkt: CoapPacket): seq[uint8] =
  var outBuf = newSeqOfCap[uint8](64 + pkt.payload.len)
  let tkl = min(pkt.token.len, 8)
  let b0 = (COAP_VERSION shl 6) or (uint8(pkt.msgType) shl 4) or uint8(tkl)
  outBuf.add(b0)
  outBuf.add(pkt.code)
  outBuf.add(uint8(pkt.msgId shr 8))
  outBuf.add(uint8(pkt.msgId and 0xFF'u16))
  for i in 0 ..< tkl:
    outBuf.add(pkt.token[i])

  # Insertion-sort indices of options by ascending option number (stable)
  var order = newSeq[int](pkt.options.len)
  for i in 0 ..< pkt.options.len: order[i] = i
  for i in 1 ..< order.len:
    let keyIdx = order[i]
    let keyNum = pkt.options[keyIdx].number
    var j = i - 1
    while j >= 0 and pkt.options[order[j]].number > keyNum:
      order[j + 1] = order[j]
      dec j
    order[j + 1] = keyIdx

  var prevNum = 0
  for idx in order:
    let opt = pkt.options[idx]
    let delta = int(opt.number) - prevNum
    prevNum = int(opt.number)
    let olen = opt.value.len

    var dNib, lNib: uint8
    var dExt, lExt: array[2, uint8]
    var dExtLen, lExtLen: int
    encodeExtNibble(delta, dNib, dExt, dExtLen)
    encodeExtNibble(olen, lNib, lExt, lExtLen)

    outBuf.add((dNib shl 4) or lNib)
    for k in 0 ..< dExtLen: outBuf.add(dExt[k])
    for k in 0 ..< lExtLen: outBuf.add(lExt[k])
    for b in opt.value: outBuf.add(b)

  if pkt.payload.len > 0:
    outBuf.add(0xFF'u8)
    for b in pkt.payload: outBuf.add(b)
  outBuf

proc decodeExtNibble(nib: uint8, wire: openArray[uint8], pos: var int, outVal: var int): bool =
  if nib < 13'u8:
    outVal = int(nib)
    return true
  elif nib == 13'u8:
    if pos + 1 > wire.len: return false
    outVal = int(wire[pos]) + 13
    inc pos
    return true
  elif nib == 14'u8:
    if pos + 2 > wire.len: return false
    outVal = ((int(wire[pos]) shl 8) or int(wire[pos + 1])) + 269
    pos += 2
    return true
  else:
    false

proc decodeCoapPacket*(wire: openArray[uint8], pkt: var CoapPacket): bool =
  if wire.len < 4:
    return false
  let ver = wire[0] shr 6
  if ver != COAP_VERSION:
    return false
  pkt.msgType = CoapType((wire[0] shr 4) and 0x03'u8)
  let tkl = int(wire[0] and 0x0F'u8)
  if tkl > 8 or 4 + tkl > wire.len:
    return false
  pkt.code = wire[1]
  pkt.msgId = (uint16(wire[2]) shl 8) or uint16(wire[3])

  pkt.token = newSeq[uint8](tkl)
  for i in 0 ..< tkl:
    pkt.token[i] = wire[4 + i]

  var pos = 4 + tkl
  var currOptNum = 0
  pkt.options = @[]
  pkt.payload = @[]

  while pos < wire.len:
    let b = wire[pos]
    inc pos
    if b == 0xFF'u8:
      # Payload marker: must be followed by >= 1 payload byte (RFC 7252 §3)
      if pos >= wire.len:
        return false
      let rem = wire.len - pos
      pkt.payload = newSeq[uint8](rem)
      for i in 0 ..< rem:
        pkt.payload[i] = wire[pos + i]
      pos = wire.len
      break

    let dNib = b shr 4
    let lNib = b and 0x0F'u8
    if dNib == 15'u8 or lNib == 15'u8:
      return false
    var delta = 0
    var olen = 0
    if not decodeExtNibble(dNib, wire, pos, delta): return false
    if not decodeExtNibble(lNib, wire, pos, olen): return false
    if pos + olen > wire.len: return false

    currOptNum += delta
    if currOptNum > 65535: return false

    var val = newSeq[uint8](olen)
    for i in 0 ..< olen:
      val[i] = wire[pos + i]
    pos += olen
    pkt.options.add(CoapOption(number: uint16(currOptNum), value: val))

  true

proc findOption*(pkt: CoapPacket, number: uint16, outIdx: var int): bool =
  for i in 0 ..< pkt.options.len:
    if pkt.options[i].number == number:
      outIdx = i
      return true
  false
