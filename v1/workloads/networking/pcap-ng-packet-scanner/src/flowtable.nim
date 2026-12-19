const
  FlowTableCap* = 2048
  FlowTableMask* = FlowTableCap - 1
  HistBins* = 8

type
  FlowKey* = object
    srcIp*: array[16, uint8]
    dstIp*: array[16, uint8]
    srcPort*: uint16
    dstPort*: uint16
    proto*: uint8
    isV6*: uint8

  FlowEntry* = object
    used*: bool
    hash*: uint64
    key*: FlowKey
    packets*: uint32
    synCount*: uint32
    capturedBytes*: uint64
    wireBytes*: uint64
    firstTsNs*: uint64
    lastTsNs*: uint64
    tcpFlagsOr*: uint8
    vlanId*: uint16
    hist*: array[HistBins, uint32]

  FlowTable* = object
    entries*: seq[FlowEntry]
    count*: uint32
    collisions*: uint32
    totalPackets*: uint64
    totalWireBytes*: uint64
    totalCapturedBytes*: uint64

proc initFlowTable*(t: var FlowTable) =
  t.entries = newSeq[FlowEntry](FlowTableCap)
  t.count = 0
  t.collisions = 0
  t.totalPackets = 0
  t.totalWireBytes = 0
  t.totalCapturedBytes = 0

proc hashKey(k: FlowKey): uint64 {.inline.} =
  var h = 14695981039346656037'u64
  for i in 0 ..< 16:
    h = (h xor uint64(k.srcIp[i])) * 1099511628211'u64
  for i in 0 ..< 16:
    h = (h xor uint64(k.dstIp[i])) * 1099511628211'u64
  h = (h xor uint64(k.srcPort)) * 1099511628211'u64
  h = (h xor uint64(k.dstPort)) * 1099511628211'u64
  h = (h xor uint64(k.proto)) * 1099511628211'u64
  h = (h xor uint64(k.isV6)) * 1099511628211'u64
  h = h xor (h shr 33)
  h = h * 0xff51afd7ed558ccd'u64
  h = h xor (h shr 33)
  result = h

proc keysEqual(a, b: FlowKey): bool {.inline.} =
  if a.srcPort != b.srcPort or a.dstPort != b.dstPort or
     a.proto != b.proto or a.isV6 != b.isV6:
    return false
  for i in 0 ..< 16:
    if a.srcIp[i] != b.srcIp[i] or a.dstIp[i] != b.dstIp[i]:
      return false
  true

proc sizeBin(wireLen: uint32): int {.inline.} =
  if wireLen <= 64'u32: 0
  elif wireLen <= 128'u32: 1
  elif wireLen <= 256'u32: 2
  elif wireLen <= 512'u32: 3
  elif wireLen <= 1024'u32: 4
  elif wireLen <= 1500'u32: 5
  elif wireLen <= 9000'u32: 6
  else: 7

proc recordFlow*(t: var FlowTable, key: FlowKey, capLen, wireLen: uint32,
                 tsNs: uint64, tcpFlags: uint8, vlanId: uint16) =
  t.totalPackets += 1
  t.totalCapturedBytes += uint64(capLen)
  t.totalWireBytes += uint64(wireLen)

  let h = hashKey(key)
  var idx = int(h and uint64(FlowTableMask))
  let b = sizeBin(wireLen)

  for probe in 0 ..< FlowTableCap:
    if not t.entries[idx].used:
      t.entries[idx].used = true
      t.entries[idx].hash = h
      t.entries[idx].key = key
      t.entries[idx].packets = 1
      t.entries[idx].synCount = if key.proto == 6'u8 and (tcpFlags and 0x02'u8) != 0'u8: 1'u32 else: 0'u32
      t.entries[idx].capturedBytes = uint64(capLen)
      t.entries[idx].wireBytes = uint64(wireLen)
      t.entries[idx].firstTsNs = tsNs
      t.entries[idx].lastTsNs = tsNs
      t.entries[idx].tcpFlagsOr = tcpFlags
      t.entries[idx].vlanId = vlanId
      t.entries[idx].hist[b] = 1
      t.count += 1
      return
    if t.entries[idx].hash == h and keysEqual(t.entries[idx].key, key):
      t.entries[idx].packets += 1
      if key.proto == 6'u8 and (tcpFlags and 0x02'u8) != 0'u8:
        t.entries[idx].synCount += 1
      t.entries[idx].capturedBytes += uint64(capLen)
      t.entries[idx].wireBytes += uint64(wireLen)
      if tsNs < t.entries[idx].firstTsNs:
        t.entries[idx].firstTsNs = tsNs
      if tsNs > t.entries[idx].lastTsNs:
        t.entries[idx].lastTsNs = tsNs
      t.entries[idx].tcpFlagsOr = t.entries[idx].tcpFlagsOr or tcpFlags
      t.entries[idx].hist[b] += 1
      return
    t.collisions += 1
    idx = (idx + 1) and FlowTableMask

proc lookupFlow*(t: FlowTable, key: FlowKey): int =
  let h = hashKey(key)
  var idx = int(h and uint64(FlowTableMask))
  for probe in 0 ..< FlowTableCap:
    if not t.entries[idx].used:
      return -1
    if t.entries[idx].hash == h and keysEqual(t.entries[idx].key, key):
      return idx
    idx = (idx + 1) and FlowTableMask
  -1
