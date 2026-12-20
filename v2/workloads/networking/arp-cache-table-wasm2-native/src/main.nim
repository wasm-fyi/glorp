{.push checks: off.}

import arp_table

var gTable: ArpTable

proc synthMac(ip: uint32, salt: uint8): MacAddr {.inline.} =
  [
    0x02'u8,
    0x1A'u8,
    uint8((ip shr 16) and 0xFF'u32),
    uint8((ip shr 8) and 0xFF'u32),
    uint8(ip and 0xFF'u32),
    salt
  ]

proc benchmark*(): uint64 {.exportc.} =
  initArpTable(gTable)

  var wire: array[28, uint8]
  var rng = 0x517cc1b727220a95'u64
  var pktSeq = 1'u32

  # Simulate 60 gateway ticks with bursts of outbound traffic, ARP replies, and gratuitous updates
  for tick in 0 ..< 60:
    # 1. Send 24 packets per tick across a working set of 220 subnet IPs (10.42.0.1 .. 10.42.0.220)
    for b in 0 ..< 24:
      rng = rng * 6364136223846793005'u64 + 1442695040888963407'u64
      let host = uint32(((rng shr 32) mod 220'u64) + 1'u64)
      let ip = 0x0A2A0000'u32 or host
      let pkt = PendingPacket(
        pktId: pktSeq,
        payloadLen: uint16(64 + (pktSeq and 511'u32)),
        ethertype: 0x0800'u16
      )
      inc pktSeq
      discard sendOrQueue(gTable, ip, pkt)

    # 2. Deliver ARP replies for Incomplete/Probe slots deterministically
    var repliesSent = 0
    for idx in 0 ..< TABLE_CAP:
      let st = gTable.slots[idx].state
      if (st == arpIncomplete or st == arpProbe) and ((idx + tick) mod 3 != 0):
        let ip = gTable.slots[idx].ip
        let reply = ArpWirePacket(
          oper: 2'u16,
          sha: synthMac(ip, 0x10'u8),
          spa: ip,
          tha: [0x00'u8, 0x50'u8, 0x56'u8, 0x01'u8, 0x02'u8, 0x03'u8],
          tpa: 0x0A2A00FE'u32
        )
        encodeArpWire(reply, wire)
        if not handleArpWire(gTable, wire):
          return 0xDEAD000500000001'u64
        inc repliesSent
        if repliesSent >= 10:
          break

    # 3. Every 5 ticks, emit a Gratuitous ARP updating a host MAC (failover/VIP move)
    if (tick mod 5) == 4:
      let host = uint32(((tick div 5) * 17 mod 200) + 1)
      let ip = 0x0A2A0000'u32 or host
      let garp = ArpWirePacket(
        oper: 1'u16,
        sha: synthMac(ip, uint8(0x80 + (tick and 15))),
        spa: ip,
        tha: [0'u8, 0'u8, 0'u8, 0'u8, 0'u8, 0'u8],
        tpa: ip
      )
      encodeArpWire(garp, wire)
      if not handleArpWire(gTable, wire):
        return 0xDEAD000500000002'u64

    tickAging(gTable)

  if gTable.hits == 0'u32 or gTable.drainedPackets == 0'u32 or gTable.gratuitousUpdates == 0'u32:
    return 0xDEAD000500000003'u64

  var h = gTable.digest
  h = mix64(h, uint64(gTable.hits))
  h = mix64(h, uint64(gTable.misses))
  h = mix64(h, uint64(gTable.drainedPackets))
  h = mix64(h, uint64(gTable.droppedPackets))
  h = mix64(h, uint64(gTable.gratuitousUpdates))
  h = mix64(h, uint64(gTable.evictions))
  h = mix64(h, uint64(gTable.activeCount))
  h
