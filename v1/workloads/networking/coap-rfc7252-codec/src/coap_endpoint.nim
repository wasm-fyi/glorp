{.push checks: off.}

import coap_codec

const
  DEDUP_RING_CAP* = 32
  MAX_BLOCK_SESSIONS* = 8
  MAX_REASSEMBLY_BYTES* = 4096

type
  DedupEntry* = object
    valid*: bool
    peerId*: uint32
    msgId*: uint16
    ackWire*: seq[uint8]

  BlockSession* = object
    active*: bool
    peerId*: uint32
    token*: seq[uint8]
    expectedSize*: int
    receivedMask*: uint64
    highestEnd*: int
    completed*: bool
    buf*: seq[uint8]

  CoapEndpoint* = object
    dedupRing*: array[DEDUP_RING_CAP, DedupEntry]
    dedupHead*: int
    sessions*: array[MAX_BLOCK_SESSIONS, BlockSession]
    rxPackets*: uint32
    dupHits*: uint32
    completedTransfers*: uint32
    digest*: uint64

proc initEndpoint*(ep: var CoapEndpoint) =
  for i in 0 ..< DEDUP_RING_CAP:
    ep.dedupRing[i].valid = false
    ep.dedupRing[i].ackWire = @[]
  ep.dedupHead = 0
  for i in 0 ..< MAX_BLOCK_SESSIONS:
    ep.sessions[i].active = false
    ep.sessions[i].buf = @[]
  ep.rxPackets = 0
  ep.dupHits = 0
  ep.completedTransfers = 0
  ep.digest = 0xcbf29ce484222325'u64

proc lookupDedup(ep: CoapEndpoint, peerId: uint32, msgId: uint16): int =
  for i in 0 ..< DEDUP_RING_CAP:
    if ep.dedupRing[i].valid and ep.dedupRing[i].peerId == peerId and ep.dedupRing[i].msgId == msgId:
      return i
  -1

proc recordDedup(ep: var CoapEndpoint, peerId: uint32, msgId: uint16, ackWire: seq[uint8]) =
  ep.dedupRing[ep.dedupHead] = DedupEntry(
    valid: true,
    peerId: peerId,
    msgId: msgId,
    ackWire: ackWire
  )
  ep.dedupHead = (ep.dedupHead + 1) mod DEDUP_RING_CAP

proc findOrAllocSession(ep: var CoapEndpoint, peerId: uint32, token: seq[uint8]): int =
  for i in 0 ..< MAX_BLOCK_SESSIONS:
    if ep.sessions[i].active and ep.sessions[i].peerId == peerId and ep.sessions[i].token == token:
      return i
  for i in 0 ..< MAX_BLOCK_SESSIONS:
    if not ep.sessions[i].active:
      ep.sessions[i].active = true
      ep.sessions[i].peerId = peerId
      ep.sessions[i].token = token
      ep.sessions[i].expectedSize = 0
      ep.sessions[i].receivedMask = 0'u64
      ep.sessions[i].highestEnd = 0
      ep.sessions[i].completed = false
      ep.sessions[i].buf = newSeq[uint8](MAX_REASSEMBLY_BYTES)
      return i
  0

proc handleInboundWire*(ep: var CoapEndpoint, peerId: uint32, wire: openArray[uint8], replyOut: var seq[uint8]): bool =
  var pkt: CoapPacket
  if not decodeCoapPacket(wire, pkt):
    return false
  inc ep.rxPackets

  # RFC 7252 §4.5 Message-ID deduplication
  let dIdx = lookupDedup(ep, peerId, pkt.msgId)
  if dIdx >= 0:
    inc ep.dupHits
    replyOut = ep.dedupRing[dIdx].ackWire
    ep.digest = mix64(ep.digest, uint64(pkt.msgId) xor 0xD00D'u64)
    return true

  ep.digest = mix64(ep.digest, (uint64(peerId) shl 24) or (uint64(pkt.code) shl 16) or uint64(pkt.msgId))
  for opt in pkt.options:
    ep.digest = mix64(ep.digest, uint64(opt.number))
    ep.digest = mixBytes(ep.digest, opt.value)

  # Check for Block1 (upload) or Block2 (download ack) option
  var b1Idx = -1
  var s1Idx = -1
  var hasB1 = findOption(pkt, OPT_BLOCK1, b1Idx)
  var hasS1 = findOption(pkt, OPT_SIZE1, s1Idx)

  var reply = CoapPacket(
    msgType: if pkt.msgType == coapCon: coapAck else: coapNon,
    code: makeCode(2, 5), # 2.05 Content
    msgId: pkt.msgId,
    token: pkt.token,
    options: @[],
    payload: @[]
  )

  if hasB1:
    var blk: CoapBlockOpt
    if not decodeBlockOpt(pkt.options[b1Idx].value, blk):
      return false
    let bSize = blockByteSize(blk.szx)
    let offset = int(blk.num) * bSize
    if offset + pkt.payload.len > MAX_REASSEMBLY_BYTES:
      return false

    let sIdx = findOrAllocSession(ep, peerId, pkt.token)
    if hasS1:
      ep.sessions[sIdx].expectedSize = int(decodeUintOpt(pkt.options[s1Idx].value))

    for i in 0 ..< pkt.payload.len:
      ep.sessions[sIdx].buf[offset + i] = pkt.payload[i]
    if blk.num < 64'u32:
      ep.sessions[sIdx].receivedMask = ep.sessions[sIdx].receivedMask or (1'u64 shl int(blk.num))
    let endPos = offset + pkt.payload.len
    if endPos > ep.sessions[sIdx].highestEnd:
      ep.sessions[sIdx].highestEnd = endPos

    reply.code = if blk.more: makeCode(2, 31) else: makeCode(2, 4) # 2.31 Continue or 2.04 Changed
    reply.options.add(CoapOption(number: OPT_BLOCK1, value: encodeBlockOpt(blk)))

    if not blk.more:
      # Check contiguous blocks received up to blk.num
      let expectedMask = if blk.num < 63'u32: ((1'u64 shl (int(blk.num) + 1)) - 1'u64) else: 0xFFFFFFFFFFFFFFFF'u64
      if (ep.sessions[sIdx].receivedMask and expectedMask) == expectedMask:
        ep.sessions[sIdx].completed = true
        inc ep.completedTransfers
        let finalLen = ep.sessions[sIdx].highestEnd
        ep.digest = mix64(ep.digest, uint64(finalLen))
        ep.digest = mixBytes(ep.digest, ep.sessions[sIdx].buf[0 ..< finalLen])
        ep.sessions[sIdx].active = false
  else:
    ep.digest = mixBytes(ep.digest, pkt.payload)
    reply.options.add(CoapOption(number: OPT_CONTENT_FORMAT, value: encodeUintOpt(50'u32))) # application/json

  replyOut = encodeCoapPacket(reply)
  if pkt.msgType == coapCon:
    recordDedup(ep, peerId, pkt.msgId, replyOut)
  true
