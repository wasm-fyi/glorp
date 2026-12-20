{.push checks: off.}

const
  TableCap* = 131072'i32
  TableMask* = TableCap - 1'i32
  MaxProbe* = 64'i32

type
  WindowSlot* = object
    key*: uint32
    epoch*: uint32       # 0 = empty; >= 1 = active epoch
    prevCount*: uint32
    curCount*: uint32

  WindowDecision* = object
    allowed*: bool
    remaining*: uint32
    weightedEstX1000*: uint64
    retryAfterMs*: uint64
    curCount*: uint32
    prevCount*: uint32

  SlidingWindowTable* = object
    slots*: array[TableCap, WindowSlot]
    liveKeys*: uint32
    reclaimed*: uint32
    rollovers*: uint32
    resets*: uint32

proc hashKey32(k: uint32): uint32 {.inline.} =
  var x = k xor 0x9e3779b9'u32
  x = (x xor (x shr 16)) * 0x7feb352d'u32
  x = (x xor (x shr 15)) * 0x846ca68b'u32
  x xor (x shr 16)

proc resetTable*(t: var SlidingWindowTable) =
  t.liveKeys = 0'u32
  t.reclaimed = 0'u32
  t.rollovers = 0'u32
  t.resets = 0'u32
  for i in 0 ..< TableCap:
    t.slots[i].key = 0'u32
    t.slots[i].epoch = 0'u32
    t.slots[i].prevCount = 0'u32
    t.slots[i].curCount = 0'u32

proc syncSlotEpoch(t: var SlidingWindowTable; idx: int32; curEpoch: uint32) {.inline.} =
  let oldEpoch = t.slots[idx].epoch
  if oldEpoch == curEpoch:
    return
  if curEpoch > oldEpoch and (curEpoch - oldEpoch) == 1'u32:
    t.slots[idx].prevCount = t.slots[idx].curCount
    t.slots[idx].curCount = 0'u32
    t.slots[idx].epoch = curEpoch
    t.rollovers += 1'u32
  else:
    t.slots[idx].prevCount = 0'u32
    t.slots[idx].curCount = 0'u32
    t.slots[idx].epoch = curEpoch
    t.resets += 1'u32

proc findOrInsertSlot(t: var SlidingWindowTable; key: uint32; curEpoch: uint32): int32 =
  let start = int32(hashKey32(key) and uint32(TableMask))
  var reclaimIdx = -1'i32

  for probe in 0'i32 ..< TableCap:
    let idx = (start + probe) and TableMask
    let ep = t.slots[idx].epoch
    if ep == 0'u32:
      let target = if reclaimIdx >= 0: reclaimIdx else: idx
      if t.slots[target].epoch != 0'u32:
        t.reclaimed += 1'u32
      else:
        t.liveKeys += 1'u32
      t.slots[target].key = key
      t.slots[target].epoch = curEpoch
      t.slots[target].prevCount = 0'u32
      t.slots[target].curCount = 0'u32
      return target

    if t.slots[idx].key == key:
      t.syncSlotEpoch(idx, curEpoch)
      return idx

    # Any entry whose epoch is >= 2 behind curEpoch has zero active weight and can be reclaimed.
    if reclaimIdx < 0 and (ep + 1'u32) < curEpoch and probe >= 4'i32:
      reclaimIdx = idx

  if reclaimIdx >= 0:
    t.reclaimed += 1'u32
    t.slots[reclaimIdx].key = key
    t.slots[reclaimIdx].epoch = curEpoch
    t.slots[reclaimIdx].prevCount = 0'u32
    t.slots[reclaimIdx].curCount = 0'u32
    return reclaimIdx
  -1'i32

proc checkSlidingWindow*(
  t: var SlidingWindowTable;
  key: uint32;
  nowMs: uint64;
  windowMs: uint64;
  limit: uint32;
  cost: uint32
): WindowDecision =
  var dec: WindowDecision
  if windowMs == 0'u64 or cost == 0'u32:
    return dec

  let curEpoch = uint32(nowMs div windowMs) + 1'u32
  let elapsed = nowMs mod windowMs
  let prevWeightNum = windowMs - elapsed # in [1 .. windowMs]

  let idx = t.findOrInsertSlot(key, curEpoch)
  if idx < 0:
    return dec

  let prevC = uint64(t.slots[idx].prevCount)
  let curC = uint64(t.slots[idx].curCount)
  let lim64 = uint64(limit)
  let cost64 = uint64(cost)

  # Exact rational comparison without floating point:
  # prevC * (W - elapsed) / W + curC + cost <= limit
  # <=> prevC * prevWeightNum + (curC + cost) * W <= limit * W
  let lhsScaled = prevC * prevWeightNum + (curC + cost64) * windowMs
  let limitScaled = lim64 * windowMs

  if lhsScaled <= limitScaled:
    t.slots[idx].curCount += cost
    dec.allowed = true
    let remScaled = limitScaled - lhsScaled
    dec.remaining = uint32(remScaled div windowMs)
    dec.weightedEstX1000 = (lhsScaled * 1000'u64) div windowMs
    dec.retryAfterMs = 0'u64
  else:
    dec.allowed = false
    let curScaled = prevC * prevWeightNum + curC * windowMs
    dec.remaining = if limitScaled > curScaled: uint32((limitScaled - curScaled) div windowMs) else: 0'u32
    dec.weightedEstX1000 = (curScaled * 1000'u64) div windowMs
    if curC + cost64 <= lim64 and prevC > 0'u64:
      let maxPrevAllowed = (lim64 - curC - cost64) * windowMs
      let maxWeightNum = maxPrevAllowed div prevC
      if prevWeightNum > maxWeightNum:
        dec.retryAfterMs = prevWeightNum - maxWeightNum
      else:
        dec.retryAfterMs = 1'u64
    else:
      dec.retryAfterMs = prevWeightNum

  dec.curCount = t.slots[idx].curCount
  dec.prevCount = t.slots[idx].prevCount
  dec

proc sweepStale*(t: var SlidingWindowTable; nowMs: uint64; windowMs: uint64): uint32 =
  if windowMs == 0'u64:
    return 0'u32
  let curEpoch = uint32(nowMs div windowMs) + 1'u32
  var swept = 0'u32
  for i in 0 ..< TableCap:
    let ep = t.slots[i].epoch
    if ep != 0'u32 and (ep + 1'u32) < curEpoch:
      t.slots[i].epoch = 0'u32
      t.slots[i].key = 0'u32
      t.slots[i].prevCount = 0'u32
      t.slots[i].curCount = 0'u32
      t.liveKeys -= 1'u32
      swept += 1'u32
  swept
