{.push checks: off.}

import coap_codec
import coap_endpoint

proc glorp_heap_reset() {.importc.}

proc verifyRoundTrips(): bool =
  # Verify 13-bit & 14-bit extended option delta/length + 8-byte token + Block2 round-trip
  var bigVal = newSeq[uint8](300)
  for i in 0 ..< bigVal.len:
    bigVal[i] = uint8((i * 13 + 7) and 0xFF)

  let pkt = CoapPacket(
    msgType: coapCon,
    code: makeCode(0, 2), # POST
    msgId: 0xBEEF'u16,
    token: @[0x11'u8, 0x22'u8, 0x33'u8, 0x44'u8, 0x55'u8, 0x66'u8, 0x77'u8, 0x88'u8],
    options: @[
      CoapOption(number: OPT_CUSTOM_DIAG, value: bigVal),
      CoapOption(number: OPT_URI_PATH, value: @[uint8('s'), uint8('e'), uint8('n'), uint8('s'), uint8('o'), uint8('r')]),
      CoapOption(number: OPT_URI_QUERY, value: @[uint8('v'), uint8('='), uint8('2')]),
      CoapOption(number: OPT_BLOCK2, value: encodeBlockOpt(CoapBlockOpt(num: 19'u32, more: true, szx: 3'u8)))
    ],
    payload: @[0x7B'u8, 0x22'u8, 0x74'u8, 0x22'u8, 0x3A'u8, 0x31'u8, 0x7D'u8]
  )
  let wire = encodeCoapPacket(pkt)
  var dec: CoapPacket
  if not decodeCoapPacket(wire, dec): return false
  if dec.msgType != pkt.msgType or dec.code != pkt.code or dec.msgId != pkt.msgId: return false
  if dec.token != pkt.token or dec.payload != pkt.payload: return false
  if dec.options.len != 4: return false
  # Options must come back sorted: URI_PATH(11), URI_QUERY(15), BLOCK2(23), CUSTOM_DIAG(2050)
  if dec.options[0].number != OPT_URI_PATH or dec.options[1].number != OPT_URI_QUERY or
     dec.options[2].number != OPT_BLOCK2 or dec.options[3].number != OPT_CUSTOM_DIAG:
    return false
  if dec.options[3].value != bigVal: return false
  var b2: CoapBlockOpt
  if not decodeBlockOpt(dec.options[2].value, b2): return false
  if b2.num != 19'u32 or not b2.more or b2.szx != 3'u8: return false
  true

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  if not verifyRoundTrips():
    return 0xDEAD000600000001'u64

  var ep: CoapEndpoint
  initEndpoint(ep)
  var digest = 0xcbf29ce484222325'u64

  # Run 6 concurrent/sequential Block1 uploads across different peers, sizes (64B, 128B, 256B blocks),
  # plus duplicate CON retransmissions and NON telemetry pings
  for xfer in 0 ..< 6:
    let peerId = uint32(0x0A000010 + xfer)
    let szx = uint8(2 + (xfer mod 3)) # 64, 128, or 256 bytes per block
    let bSize = blockByteSize(szx)
    let totalLen = bSize * (4 + (xfer mod 4)) + 19
    var fullPayload = newSeq[uint8](totalLen)
    for i in 0 ..< totalLen:
      fullPayload[i] = uint8((i * 29 + xfer * 73 + 11) and 0xFF)

    let tok = @[uint8(0xA0 + xfer), uint8(0x10 + xfer), 0x7F'u8, uint8(xfer)]
    let nBlocks = (totalLen + bSize - 1) div bSize

    # Build all block packets, send slightly out of order (swap blocks 1 and 2 when >= 4 blocks)
    var order = newSeq[int](nBlocks)
    for k in 0 ..< nBlocks: order[k] = k
    if nBlocks >= 4:
      swap(order[1], order[2])

    for step, bNum in order:
      let start = bNum * bSize
      let endPos = min(start + bSize, totalLen)
      let more = (bNum < nBlocks - 1)
      let msgId = uint16(1000 + xfer * 64 + bNum)

      let pkt = CoapPacket(
        msgType: coapCon,
        code: makeCode(0, 3), # PUT
        msgId: msgId,
        token: tok,
        options: @[
          CoapOption(number: OPT_URI_HOST, value: @[uint8('i'), uint8('o'), uint8('t')]),
          CoapOption(number: OPT_URI_PATH, value: @[uint8('f'), uint8('w')]),
          CoapOption(number: OPT_CONTENT_FORMAT, value: encodeUintOpt(42'u32)),
          CoapOption(number: OPT_BLOCK1, value: encodeBlockOpt(CoapBlockOpt(num: uint32(bNum), more: more, szx: szx))),
          CoapOption(number: OPT_SIZE1, value: encodeUintOpt(uint32(totalLen)))
        ],
        payload: fullPayload[start ..< endPos]
      )
      let wire = encodeCoapPacket(pkt)
      var replyWire: seq[uint8]
      if not handleInboundWire(ep, peerId, wire, replyWire):
        return 0xDEAD000600000002'u64

      var ackPkt: CoapPacket
      if not decodeCoapPacket(replyWire, ackPkt) or ackPkt.msgType != coapAck or ackPkt.msgId != msgId:
        return 0xDEAD000600000003'u64

      # Simulate duplicate CON retransmission on every 3rd packet
      if (step mod 3) == 1:
        var dupReply: seq[uint8]
        if not handleInboundWire(ep, peerId, wire, dupReply):
          return 0xDEAD000600000004'u64
        if dupReply != replyWire:
          return 0xDEAD000600000005'u64

    # Also send a NON observe/telemetry ping with 14-bit custom option
    let ping = CoapPacket(
      msgType: coapNon,
      code: makeCode(0, 2),
      msgId: uint16(5000 + xfer),
      token: @[uint8(xfer)],
      options: @[
        CoapOption(number: OPT_OBSERVE, value: encodeUintOpt(uint32(xfer + 1))),
        CoapOption(number: OPT_CUSTOM_DIAG, value: @[uint8(xfer), 0xAB'u8, 0xCD'u8])
      ],
      payload: @[uint8('o'), uint8('k')]
    )
    var pingReply: seq[uint8]
    if not handleInboundWire(ep, peerId, encodeCoapPacket(ping), pingReply):
      return 0xDEAD000600000006'u64
    digest = mixBytes(digest, pingReply)

  if ep.completedTransfers != 6'u32 or ep.dupHits == 0'u32:
    return 0xDEAD000600000007'u64

  digest = mix64(digest, ep.digest)
  digest = mix64(digest, uint64(ep.rxPackets))
  digest = mix64(digest, uint64(ep.dupHits))
  digest = mix64(digest, uint64(ep.completedTransfers))
  digest
