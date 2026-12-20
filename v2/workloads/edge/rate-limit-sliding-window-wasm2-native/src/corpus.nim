{.push checks: off.}

import sliding_window

proc splitmix64*(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc verifySlidingWindowKAT*(t: var SlidingWindowTable): bool =
  t.resetTable()
  let w = 10_000'u64 # 10s window
  let key = 424242'u32
  let limit = 10'u32

  # Epoch 1 (t = 2000ms): fill 8 requests into curCount
  for i in 0 ..< 8:
    let d = t.checkSlidingWindow(key, 2_000'u64, w, limit, 1'u32)
    if not d.allowed:
      return false
  if t.slots[0].epoch == 0'u32 and t.liveKeys != 1'u32:
    return false

  # Transition to Epoch 2 at 50% elapsed (t = 15_000ms): prev=8 (weight 0.5 => 4), cur=0.
  # Limit is 10, so 6 requests should succeed (4 + 6 = 10), 7th must fail!
  for i in 0 ..< 6:
    let d = t.checkSlidingWindow(key, 15_000'u64, w, limit, 1'u32)
    if not d.allowed:
      return false
  let dFail = t.checkSlidingWindow(key, 15_000'u64, w, limit, 1'u32)
  if dFail.allowed or dFail.remaining != 0'u32:
    return false

  # Advance to 75% elapsed (t = 17_500ms): prev=8 (weight 0.25 => 2), cur=6 => est=8, 2 more allowed!
  let d75a = t.checkSlidingWindow(key, 17_500'u64, w, limit, 1'u32)
  let d75b = t.checkSlidingWindow(key, 17_500'u64, w, limit, 1'u32)
  let d75c = t.checkSlidingWindow(key, 17_500'u64, w, limit, 1'u32)
  if not d75a.allowed or not d75b.allowed or d75c.allowed:
    return false

  # Exact boundary (t = 20_000ms, elapsed=0): prev=8 (from cur=8 in Epoch 2), weight=1.0 => 8, only 2 allowed!
  let dB1 = t.checkSlidingWindow(key, 20_000'u64, w, limit, 2'u32)
  let dB2 = t.checkSlidingWindow(key, 20_000'u64, w, limit, 1'u32)
  if not dB1.allowed or dB2.allowed:
    return false

  # 2-epoch idle jump (t = 40_000ms): both prev and cur must reset to 0 => full limit 10 allowed
  let dJump = t.checkSlidingWindow(key, 40_000'u64, w, limit, 10'u32)
  if not dJump.allowed or dJump.prevCount != 0'u32 or dJump.curCount != 10'u32:
    return false

  true
