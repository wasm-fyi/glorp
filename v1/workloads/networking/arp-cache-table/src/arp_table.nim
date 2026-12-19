{.push checks: off.}

const
  TABLE_CAP* = 256
  TABLE_MASK* = TABLE_CAP - 1
  QUEUE_CAP* = 8
  REACHABLE_TTL* = 30
  STALE_TTL* = 20
  PROBE_MAX_RETRIES* = 3
  INCOMPLETE_TTL* = 6

type
  MacAddr* = array[6, uint8]
  ArpState* = enum
    arpEmpty = 0
    arpIncomplete = 1
    arpReachable = 2
    arpStale = 3
    arpProbe = 4
    arpTombstone = 5

  PendingPacket* = object
    pktId*: uint32
    payloadLen*: uint16
    ethertype*: uint16

  ArpSlot* = object
    state*: ArpState
    ip*: uint32
    mac*: MacAddr
    ttl*: int32
    retries*: uint8
    lastUsedTick*: uint32
    qHead*: uint8
    qTail*: uint8
    qCount*: uint8
    queue*: array[QUEUE_CAP, PendingPacket]

  ArpWirePacket* = object
    oper*: uint16 # 1 = Request, 2 = Reply
    sha*: MacAddr
    spa*: uint32
    tha*: MacAddr
    tpa*: uint32

  ArpTable* = object
    slots*: array[TABLE_CAP, ArpSlot]
    activeCount*: int32
    tombstones*: int32
    tickNow*: uint32
    hits*: uint32
    misses*: uint32
    drainedPackets*: uint32
    droppedPackets*: uint32
    gratuitousUpdates*: uint32
    evictions*: uint32
    digest*: uint64

proc mix64*(hIn, x: uint64): uint64 {.inline.} =
  var h = hIn xor x
  h *= 0x100000001b3'u64
  h = h xor (h shr 33)
  h *= 0xff51afd7ed558ccd'u64
  h xor (h shr 33)

proc hashIp(ip: uint32): int {.inline.} =
  var x = ip
  x = x xor (x shr 16)
  x *= 0x45d9f3b'u32
  x = x xor (x shr 16)
  int(x and uint32(TABLE_MASK))

proc macEqual(a, b: MacAddr): bool {.inline.} =
  for i in 0 ..< 6:
    if a[i] != b[i]: return false
  true

proc encodeArpWire*(pkt: ArpWirePacket, buf: var array[28, uint8]) =
  # HTYPE=1 (Ethernet), PTYPE=0x0800 (IPv4), HLEN=6, PLEN=4
  buf[0] = 0'u8; buf[1] = 1'u8
  buf[2] = 0x08'u8; buf[3] = 0x00'u8
  buf[4] = 6'u8; buf[5] = 4'u8
  buf[6] = uint8(pkt.oper shr 8); buf[7] = uint8(pkt.oper and 0xFF'u16)
  for i in 0 ..< 6: buf[8 + i] = pkt.sha[i]
  buf[14] = uint8(pkt.spa shr 24); buf[15] = uint8((pkt.spa shr 16) and 0xFF'u32)
  buf[16] = uint8((pkt.spa shr 8) and 0xFF'u32); buf[17] = uint8(pkt.spa and 0xFF'u32)
  for i in 0 ..< 6: buf[18 + i] = pkt.tha[i]
  buf[24] = uint8(pkt.tpa shr 24); buf[25] = uint8((pkt.tpa shr 16) and 0xFF'u32)
  buf[26] = uint8((pkt.tpa shr 8) and 0xFF'u32); buf[27] = uint8(pkt.tpa and 0xFF'u32)

proc decodeArpWire*(buf: array[28, uint8], pkt: var ArpWirePacket): bool =
  let htype = (uint16(buf[0]) shl 8) or uint16(buf[1])
  let ptype = (uint16(buf[2]) shl 8) or uint16(buf[3])
  if htype != 1'u16 or ptype != 0x0800'u16 or buf[4] != 6'u8 or buf[5] != 4'u8:
    return false
  pkt.oper = (uint16(buf[6]) shl 8) or uint16(buf[7])
  if pkt.oper != 1'u16 and pkt.oper != 2'u16:
    return false
  for i in 0 ..< 6: pkt.sha[i] = buf[8 + i]
  pkt.spa = (uint32(buf[14]) shl 24) or (uint32(buf[15]) shl 16) or
            (uint32(buf[16]) shl 8) or uint32(buf[17])
  for i in 0 ..< 6: pkt.tha[i] = buf[18 + i]
  pkt.tpa = (uint32(buf[24]) shl 24) or (uint32(buf[25]) shl 16) or
            (uint32(buf[26]) shl 8) or uint32(buf[27])
  true

proc initArpTable*(t: var ArpTable) =
  for i in 0 ..< TABLE_CAP:
    t.slots[i].state = arpEmpty
    t.slots[i].ip = 0
    t.slots[i].ttl = 0
    t.slots[i].retries = 0
    t.slots[i].lastUsedTick = 0
    t.slots[i].qHead = 0
    t.slots[i].qTail = 0
    t.slots[i].qCount = 0
    for j in 0 ..< 6: t.slots[i].mac[j] = 0
  t.activeCount = 0
  t.tombstones = 0
  t.tickNow = 0
  t.hits = 0
  t.misses = 0
  t.drainedPackets = 0
  t.droppedPackets = 0
  t.gratuitousUpdates = 0
  t.evictions = 0
  t.digest = 0xcbf29ce484222325'u64

proc findSlot(t: var ArpTable, ip: uint32): tuple[found: bool, idx: int] =
  let start = hashIp(ip)
  var firstTomb = -1
  for step in 0 ..< TABLE_CAP:
    let idx = (start + step) and TABLE_MASK
    let st = t.slots[idx].state
    if st == arpEmpty:
      return (false, if firstTomb >= 0: firstTomb else: idx)
    elif st == arpTombstone:
      if firstTomb < 0: firstTomb = idx
    elif t.slots[idx].ip == ip:
      return (true, idx)
  (false, firstTomb)

proc evictOldest(t: var ArpTable): int =
  var oldestIdx = 0
  var oldestTick = 0xFFFFFFFF'u32
  for i in 0 ..< TABLE_CAP:
    let st = t.slots[i].state
    if st != arpEmpty and st != arpTombstone:
      if t.slots[i].lastUsedTick < oldestTick:
        oldestTick = t.slots[i].lastUsedTick
        oldestIdx = i
  t.droppedPackets += uint32(t.slots[oldestIdx].qCount)
  t.slots[oldestIdx].state = arpTombstone
  t.slots[oldestIdx].qCount = 0
  dec t.activeCount
  inc t.tombstones
  inc t.evictions
  oldestIdx

proc enqueuePending(slot: var ArpSlot, pkt: PendingPacket, t: var ArpTable) =
  if int(slot.qCount) == QUEUE_CAP:
    # Overwrite oldest queued packet (tail-drop/head-evict ring)
    slot.qHead = uint8((int(slot.qHead) + 1) mod QUEUE_CAP)
    dec slot.qCount
    inc t.droppedPackets
  slot.queue[int(slot.qTail)] = pkt
  slot.qTail = uint8((int(slot.qTail) + 1) mod QUEUE_CAP)
  inc slot.qCount

proc drainQueue(slot: var ArpSlot, t: var ArpTable) =
  while slot.qCount > 0'u8:
    let pkt = slot.queue[int(slot.qHead)]
    slot.qHead = uint8((int(slot.qHead) + 1) mod QUEUE_CAP)
    dec slot.qCount
    inc t.drainedPackets
    var macWord = 0'u64
    for i in 0 ..< 6:
      macWord = (macWord shl 8) or uint64(slot.mac[i])
    t.digest = mix64(t.digest, (uint64(pkt.pktId) shl 16) xor macWord xor uint64(pkt.payloadLen))

proc sendOrQueue*(t: var ArpTable, ip: uint32, pkt: PendingPacket): bool =
  var (found, idx) = findSlot(t, ip)
  if found:
    t.slots[idx].lastUsedTick = t.tickNow
    let st = t.slots[idx].state
    if st == arpReachable or st == arpStale or st == arpProbe:
      inc t.hits
      if st == arpStale:
        t.slots[idx].state = arpProbe
        t.slots[idx].ttl = 3
        t.slots[idx].retries = 0
      var macWord = 0'u64
      for i in 0 ..< 6: macWord = (macWord shl 8) or uint64(t.slots[idx].mac[i])
      t.digest = mix64(t.digest, uint64(ip) xor macWord xor uint64(pkt.pktId))
      return true
    else:
      inc t.misses
      enqueuePending(t.slots[idx], pkt, t)
      return false

  # Cache miss -> insert Incomplete entry (evict if near full)
  if t.activeCount >= 200 or idx < 0:
    idx = evictOldest(t)
  if t.slots[idx].state == arpTombstone:
    dec t.tombstones
  t.slots[idx].state = arpIncomplete
  t.slots[idx].ip = ip
  t.slots[idx].ttl = INCOMPLETE_TTL
  t.slots[idx].retries = 0
  t.slots[idx].lastUsedTick = t.tickNow
  t.slots[idx].qHead = 0
  t.slots[idx].qTail = 0
  t.slots[idx].qCount = 0
  for i in 0 ..< 6: t.slots[idx].mac[i] = 0
  inc t.activeCount
  inc t.misses
  enqueuePending(t.slots[idx], pkt, t)
  false

proc handleArpWire*(t: var ArpTable, raw: array[28, uint8]): bool =
  var pkt: ArpWirePacket
  if not decodeArpWire(raw, pkt):
    return false
  let isGratuitous = (pkt.oper == 1'u16 and pkt.spa == pkt.tpa) or
                     (pkt.oper == 2'u16 and pkt.spa == pkt.tpa)
  var (found, idx) = findSlot(t, pkt.spa)
  if not found:
    if pkt.oper == 2'u16 or isGratuitous:
      if t.activeCount >= 200 or idx < 0:
        idx = evictOldest(t)
      if t.slots[idx].state == arpTombstone:
        dec t.tombstones
      t.slots[idx].ip = pkt.spa
      t.slots[idx].mac = pkt.sha
      t.slots[idx].state = arpReachable
      t.slots[idx].ttl = REACHABLE_TTL
      t.slots[idx].retries = 0
      t.slots[idx].lastUsedTick = t.tickNow
      t.slots[idx].qHead = 0
      t.slots[idx].qTail = 0
      t.slots[idx].qCount = 0
      inc t.activeCount
      if isGratuitous: inc t.gratuitousUpdates
      return true
    return false

  # Existing entry update
  let macChanged = not macEqual(t.slots[idx].mac, pkt.sha)
  if isGratuitous and macChanged:
    inc t.gratuitousUpdates
  t.slots[idx].mac = pkt.sha
  t.slots[idx].state = arpReachable
  t.slots[idx].ttl = REACHABLE_TTL
  t.slots[idx].retries = 0
  t.slots[idx].lastUsedTick = t.tickNow
  drainQueue(t.slots[idx], t)
  true

proc tickAging*(t: var ArpTable) =
  inc t.tickNow
  for i in 0 ..< TABLE_CAP:
    let st = t.slots[i].state
    if st == arpEmpty or st == arpTombstone:
      continue
    dec t.slots[i].ttl
    if t.slots[i].ttl > 0:
      continue
    case st
    of arpReachable:
      t.slots[i].state = arpStale
      t.slots[i].ttl = STALE_TTL
    of arpStale:
      t.slots[i].state = arpTombstone
      dec t.activeCount
      inc t.tombstones
    of arpProbe:
      inc t.slots[i].retries
      if int(t.slots[i].retries) >= PROBE_MAX_RETRIES:
        t.slots[i].state = arpTombstone
        dec t.activeCount
        inc t.tombstones
      else:
        t.slots[i].ttl = 3
    of arpIncomplete:
      inc t.slots[i].retries
      if int(t.slots[i].retries) >= PROBE_MAX_RETRIES:
        t.droppedPackets += uint32(t.slots[i].qCount)
        t.slots[i].qCount = 0
        t.slots[i].state = arpTombstone
        dec t.activeCount
        inc t.tombstones
      else:
        t.slots[i].ttl = INCOMPLETE_TTL
    else:
      discard
