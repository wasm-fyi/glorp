# AV1 / AVIF Open Bitstream Unit (OBU) framing and LEB128 header parser

const
  OBU_SEQUENCE_HEADER* = 1'u8
  OBU_TEMPORAL_DELIMITER* = 2'u8
  OBU_FRAME_HEADER* = 3'u8
  OBU_TILE_GROUP* = 4'u8
  OBU_FRAME* = 6'u8

type
  ObuPacket* = object
    obuType*: uint8
    hasSize*: bool
    payloadOffset*: int32
    payloadSize*: int32

proc writeUleb128*(buf: ptr UncheckedArray[uint8], pos: var int32, val: uint32) =
  var v = val
  while true:
    var b = uint8(v and 0x7f'u32)
    v = v shr 7
    if v != 0'u32:
      b = b or 0x80'u8
    buf[pos] = b
    inc pos
    if v == 0'u32:
      break

proc readUleb128*(buf: ptr UncheckedArray[uint8], pos: var int32, limit: int32): uint32 =
  var res = 0'u32
  var shift = 0'u32
  for i in 0 ..< 5:
    if pos >= limit:
      return 0'u32
    let b = buf[pos]
    inc pos
    res = res or (uint32(b and 0x7f'u8) shl shift)
    if (b and 0x80'u8) == 0'u8:
      return res
    shift += 7'u32
  return res

proc writeObuHeader*(buf: ptr UncheckedArray[uint8], pos: var int32, obuType: uint8, payloadSize: uint32) =
  # obu_forbidden_bit=0, obu_type (4b), obu_extension_flag=0, obu_has_size_field=1, reserved=0
  let hdr = uint8(((obuType and 0x0f'u8) shl 3) or 0x02'u8)
  buf[pos] = hdr
  inc pos
  writeUleb128(buf, pos, payloadSize)

proc parseObuHeader*(buf: ptr UncheckedArray[uint8], pos: var int32, limit: int32): ObuPacket =
  var pkt: ObuPacket
  if pos >= limit:
    return pkt
  let hdr = buf[pos]
  inc pos
  pkt.obuType = (hdr shr 3) and 0x0f'u8
  let extFlag = (hdr and 0x04'u8) != 0'u8
  pkt.hasSize = (hdr and 0x02'u8) != 0'u8
  if extFlag and pos < limit:
    inc pos
  if pkt.hasSize:
    pkt.payloadSize = int32(readUleb128(buf, pos, limit))
  else:
    pkt.payloadSize = limit - pos
  pkt.payloadOffset = pos
  pos += pkt.payloadSize
  return pkt
