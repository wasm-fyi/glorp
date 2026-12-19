# BPF Maps (Hash, Array, ProgArray), Ring Buffer Telemetry, and Helper Trampolines

import ebpf_isa

const
  BPF_HASH_SLOTS* = 128
  BPF_ARRAY_SLOTS* = 16
  BPF_PROG_SLOTS* = 8
  BPF_RINGBUF_BYTES* = 4096

type
  FlowValue* = object
    tokens*: int64
    lastTs*: uint64
    packets*: uint64
    bytes*: uint64

  HashSlot* = object
    used*: uint32
    key*: uint64
    val*: FlowValue

  ProgSlot* = object
    insns*: ptr BpfInsn
    count*: int32
    verified*: uint32

  BpfSandbox* = object
    hashMap*: array[BPF_HASH_SLOTS, HashSlot]
    arrayMap*: array[BPF_ARRAY_SLOTS, uint64]
    progArray*: array[BPF_PROG_SLOTS, ProgSlot]
    ringBuf*: array[BPF_RINGBUF_BYTES, uint8]
    ringHead*: uint32
    ringEvents*: uint64
    ringBytes*: uint64
    hashHits*: uint64
    hashInserts*: uint64

proc ebpf_simd_classify_pkt*(pkt: ptr uint8, pktLen: uint32, outKey16: ptr uint8): uint64 {.importc, cdecl.}

proc initSandbox*(sb: var BpfSandbox) =
  for i in 0 ..< BPF_HASH_SLOTS:
    sb.hashMap[i].used = 0'u32
    sb.hashMap[i].key = 0'u64
    sb.hashMap[i].val = FlowValue(tokens: 0'i64, lastTs: 0'u64, packets: 0'u64, bytes: 0'u64)
  for i in 0 ..< BPF_ARRAY_SLOTS:
    sb.arrayMap[i] = 0'u64
  for i in 0 ..< BPF_PROG_SLOTS:
    sb.progArray[i] = ProgSlot(insns: nil, count: 0'i32, verified: 0'u32)
  for i in 0 ..< BPF_RINGBUF_BYTES:
    sb.ringBuf[i] = 0'u8
  sb.ringHead = 0'u32
  sb.ringEvents = 0'u64
  sb.ringBytes = 0'u64
  sb.hashHits = 0'u64
  sb.hashInserts = 0'u64

proc hashU64(k: uint64): uint32 {.inline.} =
  var x = k * 0x9E3779B97F4A7C15'u64
  x = x xor (x shr 30)
  x = x * 0xBF58476D1CE4E5B9'u64
  x = x xor (x shr 27)
  return uint32(x and uint64(BPF_HASH_SLOTS - 1))

proc lookupHash(sb: ptr BpfSandbox, key: uint64): pointer =
  let start = hashU64(key)
  for step in 0'u32 ..< uint32(BPF_HASH_SLOTS):
    let idx = (start + step) and uint32(BPF_HASH_SLOTS - 1)
    if sb.hashMap[idx].used == 0'u32:
      return nil
    if sb.hashMap[idx].key == key:
      sb.hashHits += 1'u64
      return addr sb.hashMap[idx].val
  return nil

proc updateHash(sb: ptr BpfSandbox, key: uint64, valPtr: ptr FlowValue): int64 =
  let start = hashU64(key)
  var firstEmpty = -1'i32
  for step in 0'u32 ..< uint32(BPF_HASH_SLOTS):
    let idx = (start + step) and uint32(BPF_HASH_SLOTS - 1)
    if sb.hashMap[idx].used == 0'u32:
      if firstEmpty < 0:
        firstEmpty = int32(idx)
      break
    if sb.hashMap[idx].key == key:
      sb.hashMap[idx].val = valPtr[]
      return 0'i64
  if firstEmpty >= 0:
    sb.hashMap[firstEmpty].used = 1'u32
    sb.hashMap[firstEmpty].key = key
    sb.hashMap[firstEmpty].val = valPtr[]
    sb.hashInserts += 1'u64
    return 0'i64
  return -1'i64

proc glorp_bpf_helper_call*(
  ctxPtr: pointer,
  helperId: int32,
  r1, r2, r3, r4, r5: uint64
): uint64 {.exportc, cdecl.} =
  discard r5
  let sb = cast[ptr BpfSandbox](ctxPtr)
  if sb == nil:
    return 0'u64

  case helperId
  of BPF_FUNC_map_lookup_elem:
    # r1 = mapId (1=hash, 2=array), r2 = ptr to key (uint64 or uint32)
    let mapId = uint32(r1)
    if mapId == 1'u32:
      let key = cast[ptr uint64](cast[uint](r2))[]
      return uint64(cast[uint](lookupHash(sb, key)))
    elif mapId == 2'u32:
      let idx = cast[ptr uint32](cast[uint](r2))[]
      if idx < uint32(BPF_ARRAY_SLOTS):
        return uint64(cast[uint](addr sb.arrayMap[idx]))
      return 0'u64
    return 0'u64

  of BPF_FUNC_map_update_elem:
    # r1 = mapId, r2 = keyPtr, r3 = valPtr, r4 = flags
    discard r4
    let mapId = uint32(r1)
    if mapId == 1'u32:
      let key = cast[ptr uint64](cast[uint](r2))[]
      let valPtr = cast[ptr FlowValue](cast[uint](r3))
      return uint64(updateHash(sb, key, valPtr))
    elif mapId == 2'u32:
      let idx = cast[ptr uint32](cast[uint](r2))[]
      let val = cast[ptr uint64](cast[uint](r3))[]
      if idx < uint32(BPF_ARRAY_SLOTS):
        sb.arrayMap[idx] = val
        return 0'u64
    return cast[uint64](-1'i64)

  of BPF_FUNC_ringbuf_output:
    # r1 = rbId, r2 = dataPtr, r3 = size, r4 = flags
    discard r1; discard r4
    let sz = uint32(r3)
    if sz == 0'u32 or sz > 256'u32:
      return cast[uint64](-1'i64)
    let src = cast[ptr UncheckedArray[uint8]](cast[uint](r2))
    var head = sb.ringHead
    for i in 0'u32 ..< sz:
      sb.ringBuf[head] = src[i]
      head = (head + 1'u32) and uint32(BPF_RINGBUF_BYTES - 1)
    sb.ringHead = head
    sb.ringEvents += 1'u64
    sb.ringBytes += uint64(sz)
    return 0'u64

  of BPF_FUNC_simd_classify:
    # r1 = pktPtr, r2 = pktLen, r3 = outKey16Ptr
    let pkt = cast[ptr uint8](cast[uint](r1))
    let pktLen = uint32(r2)
    let outKey = cast[ptr uint8](cast[uint](r3))
    return ebpf_simd_classify_pkt(pkt, pktLen, outKey)

  else:
    return 0'u64

proc glorp_bpf_tail_call_lookup*(
  ctxPtr: pointer,
  progArrayId: uint32,
  slotIdx: uint32,
  outInsns: ptr ptr BpfInsn,
  outCount: ptr int32
): int32 {.exportc, cdecl.} =
  discard progArrayId
  let sb = cast[ptr BpfSandbox](ctxPtr)
  if sb == nil or slotIdx >= uint32(BPF_PROG_SLOTS):
    return 0'i32
  let slot = sb.progArray[slotIdx]
  if slot.verified == 0'u32 or slot.insns == nil or slot.count <= 0'i32:
    return 0'i32
  outInsns[] = slot.insns
  outCount[] = slot.count
  return 1'i32
