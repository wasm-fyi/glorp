{.push checks: off.}

import sliding_window, corpus

var gTable: SlidingWindowTable

proc fnv1aU64(hIn: uint64, v: uint64): uint64 {.inline.} =
  var h = hIn
  for s in 0 ..< 8:
    h = (h xor ((v shr uint64(s * 8)) and 0xff'u64)) * 1099511628211'u64
  h

proc benchmark*(): uint64 {.exportc.} =
  if not verifySlidingWindowKAT(gTable):
    return 0xDEAD0001'u64

  gTable.resetTable()
  var rng = 0x85ebca6b27d4eb4f'u64
  var h = 14695981039346656037'u64

  let windowMs = 60_000'u64
  var nowMs = 60_000'u64
  var allowedTotal = 0'u64
  var deniedTotal = 0'u64

  # Populate and exercise 65,536 (64k) distinct tenant keys across multiple window transitions.
  for i in 0'u32 ..< 96_000'u32:
    let r = splitmix64(rng)
    # First 65,536 iterations guarantee hitting all 64k tenant keys; remaining 30k create hot-tenant skew.
    let tenantKey =
      if i < 65_536'u32:
        (i xor 0x5A5A'u32) + 1'u32
      elif (r and 3'u64) != 0'u64:
        uint32((r shr 8) mod 4096'u64) + 1'u32
      else:
        uint32((r shr 8) mod 65_536'u64) + 1'u32

    let tier = tenantKey and 3'u32
    let limit =
      case tier
      of 0'u32: 12'u32
      of 1'u32: 30'u32
      of 2'u32: 80'u32
      else: 200'u32

    let cost = if ((r shr 32) and 15'u64) == 0'u64: 3'u32 else: 1'u32
    nowMs += 1'u64 + ((r shr 40) and 3'u64)

    let dec = gTable.checkSlidingWindow(tenantKey, nowMs, windowMs, limit, cost)
    if dec.allowed:
      allowedTotal += 1'u64
    else:
      deniedTotal += 1'u64

    h = fnv1aU64(h, if dec.allowed: 1'u64 else: 0'u64)
    h = fnv1aU64(h, uint64(dec.remaining))
    h = fnv1aU64(h, dec.weightedEstX1000)
    h = fnv1aU64(h, dec.retryAfterMs)

    if (i and 16383'u32) == 16383'u32:
      let swept = gTable.sweepStale(nowMs, windowMs)
      h = fnv1aU64(h, uint64(swept))

  h = fnv1aU64(h, allowedTotal)
  h = fnv1aU64(h, deniedTotal)
  h = fnv1aU64(h, uint64(gTable.liveKeys))
  h = fnv1aU64(h, uint64(gTable.rollovers))
  h = fnv1aU64(h, uint64(gTable.resets))
  h
