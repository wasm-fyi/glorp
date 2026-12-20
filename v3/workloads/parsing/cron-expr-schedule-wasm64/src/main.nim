{.push checks: off.}

import cron

proc mix64(h: uint64, v: uint64): uint64 =
  var x = h xor v
  x = x * 1099511628211'u64
  x = x xor (x shr 31)
  x

const
  ValidExprs: array[22, cstring] = [
    "*/15 * * * *",
    "0 9-17/2 * * MON-FRI",
    "30 4 1,15 * *",
    "0 0 29 2 *",
    "15 10 L * ?",
    "0 8 L-3 * *",
    "0 9 15W * *",
    "45 17 LW * *",
    "0 12 * * 5L",
    "0 8 * * MON#3",
    "5 0 * JAN,APR,JUL,OCT MON-WED",
    "0 22 * * 1-5",
    "*/10 */6 * * SUN",
    "0 0 1-7 * 0",
    "30 */4 10-20/3 MAR-SEP TUE,THU",
    "0 0 * * 7",
    "*/20 15 10 * * *",
    "59 59 23 31 DEC *",
    "@daily",
    "@weekly",
    "@monthly",
    "@yearly"
  ]

  InvalidExprs: array[6, cstring] = [
    "",
    "* * *",
    "60 * * * *",
    "0 24 * * *",
    "0 0 32 * *",
    "0 0 * FOOBAR *"
  ]

proc benchmark*(): uint64 {.exportc.} =
  var h: uint64 = 14695981039346656037'u64

  # Verify leap-year and calendar invariants
  let feb29 = parseCron("0 0 29 2 *")
  if not feb29.ok: return 0xDEAD0001'u64
  let start2023 = toEpoch(DateTime(year: 2023, month: 1, day: 1, hour: 0, minute: 0, second: 0))
  let tLeap1 = nextTrigger(feb29.sched, start2023)
  let dtLeap1 = fromEpoch(tLeap1)
  if dtLeap1.year != 2024 or dtLeap1.month != 2 or dtLeap1.day != 29:
    return 0xDEAD0002'u64
  let tLeap2 = nextTrigger(feb29.sched, tLeap1)
  let dtLeap2 = fromEpoch(tLeap2)
  if dtLeap2.year != 2028 or dtLeap2.month != 2 or dtLeap2.day != 29:
    return 0xDEAD0003'u64

  # Verify 15W modifier: 2025-02-15 is Saturday -> Friday 2025-02-14
  # 2025-06-15 is Sunday -> Monday 2025-06-16
  let w15 = parseCron("0 9 15W * *")
  if not w15.ok: return 0xDEAD0004'u64
  let tFebW = nextTrigger(w15.sched, toEpoch(DateTime(year: 2025, month: 2, day: 1, hour: 0, minute: 0, second: 0)))
  let dtFebW = fromEpoch(tFebW)
  if dtFebW.day != 14 or dtFebW.hour != 9:
    return 0xDEAD0005'u64
  let tJunW = nextTrigger(w15.sched, toEpoch(DateTime(year: 2025, month: 6, day: 1, hour: 0, minute: 0, second: 0)))
  let dtJunW = fromEpoch(tJunW)
  if dtJunW.day != 16 or dtJunW.hour != 9:
    return 0xDEAD0006'u64

  # Verify 5L (last Friday of 2026-12: 2026-12-25)
  let lastFri = parseCron("0 12 * * 5L")
  if not lastFri.ok: return 0xDEAD0007'u64
  let t5L = nextTrigger(lastFri.sched, toEpoch(DateTime(year: 2026, month: 12, day: 1, hour: 0, minute: 0, second: 0)))
  let dt5L = fromEpoch(t5L)
  if dt5L.year != 2026 or dt5L.month != 12 or dt5L.day != 25:
    return 0xDEAD0008'u64

  # Verify MON#3 (3rd Monday of 2026-12: 2026-12-21)
  let mon3 = parseCron("0 8 * * MON#3")
  if not mon3.ok: return 0xDEAD0009'u64
  let tM3 = nextTrigger(mon3.sched, toEpoch(DateTime(year: 2026, month: 12, day: 1, hour: 0, minute: 0, second: 0)))
  let dtM3 = fromEpoch(tM3)
  if dtM3.year != 2026 or dtM3.month != 12 or dtM3.day != 21:
    return 0xDEAD000A'u64

  # Validate invalid expressions are rejected
  for i in 0 ..< InvalidExprs.len:
    let bad = parseCron(InvalidExprs[i])
    if bad.ok:
      return 0xDEAD000B'u64
    h = mix64(h, uint64(i) + 100'u64)

  # Evaluate full corpus across 4 starting epochs, 5 triggers each
  let baseEpochs: array[4, int64] = [
    toEpoch(DateTime(year: 2024, month: 2, day: 28, hour: 23, minute: 50, second: 0)),
    toEpoch(DateTime(year: 2025, month: 6, day: 14, hour: 8, minute: 30, second: 15)),
    toEpoch(DateTime(year: 2026, month: 12, day: 18, hour: 15, minute: 19, second: 0)),
    toEpoch(DateTime(year: 2027, month: 12, day: 31, hour: 23, minute: 59, second: 59))
  ]

  for idx in 0 ..< ValidExprs.len:
    let pr = parseCron(ValidExprs[idx])
    if not pr.ok:
      return 0xDEAD0100'u64 + uint64(idx)
    h = mix64(h, pr.sched.secMask)
    h = mix64(h, pr.sched.minMask)
    h = mix64(h, uint64(pr.sched.hourMask))
    h = mix64(h, uint64(pr.sched.domMask))
    h = mix64(h, uint64(pr.sched.monthMask))
    h = mix64(h, uint64(pr.sched.dowMask))
    for eIdx in 0 ..< baseEpochs.len:
      var cur = baseEpochs[eIdx]
      for step in 0 ..< 5:
        cur = nextTrigger(pr.sched, cur)
        if cur < 0:
          return 0xDEAD0200'u64 + uint64(idx)
        h = mix64(h, cast[uint64](cur))

  return h
