{.push checks: off.}

type
  DateTime* = object
    year*: int32
    month*: int32  # 1..12
    day*: int32    # 1..31
    hour*: int32   # 0..23
    minute*: int32 # 0..59
    second*: int32 # 0..59

  CronSchedule* = object
    hasSeconds*: bool
    secMask*: uint64
    minMask*: uint64
    hourMask*: uint32
    domMask*: uint32     # bits 1..31
    monthMask*: uint16   # bits 1..12
    dowMask*: uint8      # bits 0..6 (0 = Sun)
    domStar*: bool
    dowStar*: bool
    domLast*: bool
    domLastOffset*: int32
    domWeekdayLast*: bool
    domWeekdayMask*: uint32 # bits 1..31 for <N>W
    dowLastMask*: uint8     # bits 0..6 for <D>L
    dowNthMask*: array[7, uint8] # bit k (1..5) set for dow 0..6 if D#k

  ParseResult* = object
    ok*: bool
    sched*: CronSchedule

const
  MonthNames: array[12, cstring] = [
    "JAN", "FEB", "MAR", "APR", "MAY", "JUN",
    "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"
  ]
  DowNames: array[7, cstring] = [
    "SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"
  ]

proc isLeapYear*(y: int32): bool =
  (y mod 4 == 0) and ((y mod 100 != 0) or (y mod 400 == 0))

proc daysInMonth*(y, m: int32): int32 =
  case m
  of 1, 3, 5, 7, 8, 10, 12: 31
  of 4, 6, 9, 11: 30
  of 2:
    if isLeapYear(y): 29 else: 28
  else: 0

# Howard Hinnant's civil-from-days / days-from-civil algorithm (epoch 1970-01-01)
proc daysFromCivil*(y0, m0, d: int32): int64 =
  var y = int64(y0)
  if m0 <= 2: y -= 1
  let era = (if y >= 0: y else: y - 399) div 400
  let yoe = y - era * 400
  let mAdj = int64(m0) + (if m0 > 2: -3 else: 9)
  let doy = (153 * mAdj + 2) div 5 + int64(d) - 1
  let doe = yoe * 365 + yoe div 4 - yoe div 100 + doy
  era * 146097 + doe - 719468

proc civilFromDays*(z0: int64): tuple[y, m, d: int32] =
  let z = z0 + 719468
  let era = (if z >= 0: z else: z - 146096) div 146097
  let doe = z - era * 146097
  let yoe = (doe - doe div 1460 + doe div 36524 - doe div 146096) div 365
  let y = yoe + era * 400
  let doy = doe - (365 * yoe + yoe div 4 - yoe div 100)
  let mp = (5 * doy + 2) div 153
  let d = int32(doy - (153 * mp + 2) div 5 + 1)
  let m = int32(mp + (if mp < 10: 3 else: -9))
  let year = int32(y + (if m <= 2: 1 else: 0))
  (year, m, d)

proc dayOfWeek*(y, m, d: int32): int32 =
  # 1970-01-01 was Thursday (4)
  let days = daysFromCivil(y, m, d)
  var w = (days + 4) mod 7
  if w < 0: w += 7
  int32(w)

proc toEpoch*(dt: DateTime): int64 =
  let days = daysFromCivil(dt.year, dt.month, dt.day)
  days * 86400'i64 + int64(dt.hour) * 3600'i64 + int64(dt.minute) * 60'i64 + int64(dt.second)

proc fromEpoch*(epoch: int64): DateTime =
  var days = epoch div 86400'i64
  var rem = epoch mod 86400'i64
  if rem < 0:
    rem += 86400'i64
    days -= 1
  let (y, m, d) = civilFromDays(days)
  let h = int32(rem div 3600'i64)
  rem = rem mod 3600'i64
  let mn = int32(rem div 60'i64)
  let s = int32(rem mod 60'i64)
  DateTime(year: y, month: m, day: d, hour: h, minute: mn, second: s)

proc toUpperChar(c: char): char =
  if c >= 'a' and c <= 'z':
    chr(ord(c) - 32)
  else:
    c

proc eqNoCase(buf: cstring, s, e: int32, lit: cstring): bool =
  var i: int32 = 0
  while lit[i] != '\0':
    if s + i >= e:
      return false
    if toUpperChar(buf[s + i]) != lit[i]:
      return false
    i += 1
  return s + i == e

proc parseIntRange(buf: cstring, pos: var int32, limit: int32, val: var int32): bool =
  if pos >= limit or buf[pos] < '0' or buf[pos] > '9':
    return false
  var acc: int32 = 0
  while pos < limit and buf[pos] >= '0' and buf[pos] <= '9':
    acc = acc * 10 + int32(ord(buf[pos]) - ord('0'))
    if acc > 10000:
      return false
    pos += 1
  val = acc
  return true

proc parseNamedOrInt(buf: cstring, s, e: int32, isMonth, isDow: bool, val: var int32): bool =
  if s >= e: return false
  if buf[s] >= '0' and buf[s] <= '9':
    var p = s
    if not parseIntRange(buf, p, e, val): return false
    return p == e
  if isMonth and (e - s == 3):
    for i in 0'i32 .. 11'i32:
      if eqNoCase(buf, s, e, MonthNames[i]):
        val = i + 1
        return true
  if isDow and (e - s == 3):
    for i in 0'i32 .. 6'i32:
      if eqNoCase(buf, s, e, DowNames[i]):
        val = i
        return true
  return false

proc parseSimpleMask(buf: cstring, fs, fe: int32, minV, maxV: int32, isMonth, isDow: bool,
                     maskOut: var uint64, isStar: var bool): bool =
  maskOut = 0'u64
  isStar = false
  if fs >= fe: return false
  if fe - fs == 1 and (buf[fs] == '*' or (buf[fs] == '?' and (isDow or not isMonth))):
    isStar = true
    for v in minV .. maxV:
      let bit = if isDow and v == 7: 0 else: v
      maskOut = maskOut or (1'u64 shl bit)
    return true

  var cur = fs
  while cur < fe:
    var comma = cur
    while comma < fe and buf[comma] != ',':
      comma += 1
    if comma == cur: return false

    var slash: int32 = -1
    var k = cur
    while k < comma:
      if buf[k] == '/':
        slash = k
        break
      k += 1

    let baseEnd = if slash >= 0: slash else: comma
    var step: int32 = 1
    if slash >= 0:
      var sp = slash + 1
      if not parseIntRange(buf, sp, comma, step) or sp != comma or step <= 0:
        return false

    var dash: int32 = -1
    k = cur
    while k < baseEnd:
      if buf[k] == '-':
        dash = k
        break
      k += 1

    var lo, hi: int32
    if baseEnd - cur == 1 and buf[cur] == '*':
      lo = minV
      hi = if isDow: 6 else: maxV
    elif dash >= 0:
      if not parseNamedOrInt(buf, cur, dash, isMonth, isDow, lo): return false
      if not parseNamedOrInt(buf, dash + 1, baseEnd, isMonth, isDow, hi): return false
      if isDow and hi == 7 and lo <= 6:
        hi = 6
        maskOut = maskOut or 1'u64 # include Sunday
    else:
      if not parseNamedOrInt(buf, cur, baseEnd, isMonth, isDow, lo): return false
      hi = if slash >= 0: (if isDow: 6 else: maxV) else: lo

    if lo < minV or hi > maxV or lo > hi:
      return false

    var v = lo
    while v <= hi:
      let bit = if isDow and v == 7: 0 else: v
      maskOut = maskOut or (1'u64 shl bit)
      v += step

    if comma == fe:
      break
    cur = comma + 1

  return maskOut != 0'u64

proc parseDomField(buf: cstring, fs, fe: int32, sched: var CronSchedule): bool =
  if fs >= fe: return false
  if fe - fs == 1 and (buf[fs] == '*' or buf[fs] == '?'):
    sched.domStar = true
    for d in 1 .. 31:
      sched.domMask = sched.domMask or (1'u32 shl d)
    return true

  var cur = fs
  while cur < fe:
    var comma = cur
    while comma < fe and buf[comma] != ',':
      comma += 1
    if comma == cur: return false

    if eqNoCase(buf, cur, comma, "L"):
      sched.domLast = true
      sched.domLastOffset = 0
    elif eqNoCase(buf, cur, comma, "LW"):
      sched.domWeekdayLast = true
    elif (comma - cur >= 3) and toUpperChar(buf[cur]) == 'L' and buf[cur + 1] == '-':
      var off: int32 = 0
      var p = cur + 2
      if not parseIntRange(buf, p, comma, off) or p != comma or off < 1 or off > 30:
        return false
      sched.domLast = true
      sched.domLastOffset = off
    elif (comma - cur >= 2) and toUpperChar(buf[comma - 1]) == 'W':
      var dayVal: int32 = 0
      var p = cur
      if not parseIntRange(buf, p, comma - 1, dayVal) or p != comma - 1 or dayVal < 1 or dayVal > 31:
        return false
      sched.domWeekdayMask = sched.domWeekdayMask or (1'u32 shl dayVal)
    else:
      var tmpMask: uint64 = 0
      var tmpStar = false
      if not parseSimpleMask(buf, cur, comma, 1, 31, false, false, tmpMask, tmpStar):
        return false
      sched.domMask = sched.domMask or uint32(tmpMask)

    if comma == fe:
      break
    cur = comma + 1

  return true

proc parseDowField(buf: cstring, fs, fe: int32, sched: var CronSchedule): bool =
  if fs >= fe: return false
  if fe - fs == 1 and (buf[fs] == '*' or buf[fs] == '?'):
    sched.dowStar = true
    sched.dowMask = 0x7F'u8
    return true

  var cur = fs
  while cur < fe:
    var comma = cur
    while comma < fe and buf[comma] != ',':
      comma += 1
    if comma == cur: return false

    var hashPos: int32 = -1
    var k = cur
    while k < comma:
      if buf[k] == '#':
        hashPos = k
        break
      k += 1

    if hashPos >= 0:
      var dowVal: int32 = 0
      var nthVal: int32 = 0
      if not parseNamedOrInt(buf, cur, hashPos, false, true, dowVal): return false
      var p = hashPos + 1
      if not parseIntRange(buf, p, comma, nthVal) or p != comma: return false
      if dowVal == 7: dowVal = 0
      if dowVal < 0 or dowVal > 6 or nthVal < 1 or nthVal > 5: return false
      sched.dowNthMask[dowVal] = sched.dowNthMask[dowVal] or uint8(1'u8 shl nthVal)
    elif (comma - cur >= 2) and toUpperChar(buf[comma - 1]) == 'L':
      var dowVal: int32 = 0
      if not parseNamedOrInt(buf, cur, comma - 1, false, true, dowVal): return false
      if dowVal == 7: dowVal = 0
      if dowVal < 0 or dowVal > 6: return false
      sched.dowLastMask = sched.dowLastMask or uint8(1'u8 shl dowVal)
    else:
      var tmpMask: uint64 = 0
      var tmpStar = false
      if not parseSimpleMask(buf, cur, comma, 0, 7, false, true, tmpMask, tmpStar):
        return false
      sched.dowMask = sched.dowMask or uint8(tmpMask and 0x7F'u64)

    if comma == fe:
      break
    cur = comma + 1

  return true

proc cstrlen(s: cstring): int32 =
  var n: int32 = 0
  while s[n] != '\0':
    n += 1
  n

proc initDefaultSched(): CronSchedule =
  CronSchedule(
    hasSeconds: false,
    secMask: 1'u64,
    minMask: 0'u64,
    hourMask: 0'u32,
    domMask: 0'u32,
    monthMask: 0'u16,
    dowMask: 0'u8,
    domStar: false,
    dowStar: false,
    domLast: false,
    domLastOffset: 0,
    domWeekdayLast: false,
    domWeekdayMask: 0'u32,
    dowLastMask: 0'u8
  )

proc parseCron*(expr: cstring): ParseResult =
  var res = ParseResult(ok: false, sched: initDefaultSched())
  let n = cstrlen(expr)
  var s: int32 = 0
  while s < n and (expr[s] == ' ' or expr[s] == '\t'):
    s += 1
  var e = n
  while e > s and (expr[e - 1] == ' ' or expr[e - 1] == '\t'):
    e -= 1
  if s >= e: return res

  # Macro presets
  if expr[s] == '@':
    if eqNoCase(expr, s, e, "@YEARLY") or eqNoCase(expr, s, e, "@ANNUALLY"):
      return parseCron("0 0 1 1 *")
    elif eqNoCase(expr, s, e, "@MONTHLY"):
      return parseCron("0 0 1 * *")
    elif eqNoCase(expr, s, e, "@WEEKLY"):
      return parseCron("0 0 * * 0")
    elif eqNoCase(expr, s, e, "@DAILY") or eqNoCase(expr, s, e, "@MIDNIGHT"):
      return parseCron("0 0 * * *")
    elif eqNoCase(expr, s, e, "@HOURLY"):
      return parseCron("0 * * * *")
    else:
      return res

  var fStart: array[6, int32]
  var fEnd: array[6, int32]
  var fCount: int32 = 0
  var p = s
  while p < e:
    while p < e and (expr[p] == ' ' or expr[p] == '\t'):
      p += 1
    if p >= e: break
    if fCount >= 6: return res
    fStart[fCount] = p
    while p < e and expr[p] != ' ' and expr[p] != '\t':
      p += 1
    fEnd[fCount] = p
    fCount += 1

  if fCount != 5 and fCount != 6:
    return res

  var idx: int32 = 0
  var tmpMask: uint64 = 0
  var tmpStar = false

  if fCount == 6:
    res.sched.hasSeconds = true
    if not parseSimpleMask(expr, fStart[idx], fEnd[idx], 0, 59, false, false, tmpMask, tmpStar):
      return res
    res.sched.secMask = tmpMask
    idx += 1
  else:
    res.sched.hasSeconds = false
    res.sched.secMask = 1'u64

  if not parseSimpleMask(expr, fStart[idx], fEnd[idx], 0, 59, false, false, tmpMask, tmpStar):
    return res
  res.sched.minMask = tmpMask
  idx += 1

  if not parseSimpleMask(expr, fStart[idx], fEnd[idx], 0, 23, false, false, tmpMask, tmpStar):
    return res
  res.sched.hourMask = uint32(tmpMask)
  idx += 1

  if not parseDomField(expr, fStart[idx], fEnd[idx], res.sched):
    return res
  idx += 1

  if not parseSimpleMask(expr, fStart[idx], fEnd[idx], 1, 12, true, false, tmpMask, tmpStar):
    return res
  res.sched.monthMask = uint16(tmpMask)
  idx += 1

  if not parseDowField(expr, fStart[idx], fEnd[idx], res.sched):
    return res

  res.ok = true
  return res

proc matchDom(sched: CronSchedule, y, m, d: int32): bool =
  if (sched.domMask and (1'u32 shl d)) != 0'u32:
    return true
  let dim = daysInMonth(y, m)
  if sched.domLast:
    let target = dim - sched.domLastOffset
    if target >= 1 and d == target:
      return true
  if sched.domWeekdayLast:
    # Last weekday (Mon-Fri) of month
    var lw = dim
    let w = dayOfWeek(y, m, lw)
    if w == 6: lw -= 1
    elif w == 0: lw -= 2
    if d == lw:
      return true
  if sched.domWeekdayMask != 0'u32:
    for targetDay in 1'i32 .. dim:
      if (sched.domWeekdayMask and (1'u32 shl targetDay)) != 0'u32:
        let w = dayOfWeek(y, m, targetDay)
        var nearest = targetDay
        if w == 6: # Saturday
          if targetDay == 1: nearest = 3
          else: nearest = targetDay - 1
        elif w == 0: # Sunday
          if targetDay == dim: nearest = dim - 2
          else: nearest = targetDay + 1
        if d == nearest:
          return true
  return false

proc matchDow(sched: CronSchedule, y, m, d: int32): bool =
  let w = dayOfWeek(y, m, d)
  if (sched.dowMask and uint8(1'u8 shl w)) != 0'u8:
    return true
  let dim = daysInMonth(y, m)
  if (sched.dowLastMask and uint8(1'u8 shl w)) != 0'u8:
    if d + 7 > dim:
      return true
  if sched.dowNthMask[w] != 0'u8:
    let nth = ((d - 1) div 7) + 1
    if nth >= 1 and nth <= 5 and (sched.dowNthMask[w] and uint8(1'u8 shl nth)) != 0'u8:
      return true
  return false

proc matchDay*(sched: CronSchedule, y, m, d: int32): bool =
  if sched.domStar and sched.dowStar:
    return true
  elif sched.domStar:
    return matchDow(sched, y, m, d)
  elif sched.dowStar:
    return matchDom(sched, y, m, d)
  else:
    return matchDom(sched, y, m, d) or matchDow(sched, y, m, d)

proc nextSetBit64(mask: uint64, start, maxV: int32): int32 =
  for i in start .. maxV:
    if (mask and (1'u64 shl i)) != 0'u64:
      return i
  return -1

proc nextSetBit32(mask: uint32, start, maxV: int32): int32 =
  for i in start .. maxV:
    if (mask and (1'u32 shl i)) != 0'u32:
      return i
  return -1

proc nextSetBit16(mask: uint16, start, maxV: int32): int32 =
  for i in start .. maxV:
    if (mask and (1'u16 shl i)) != 0'u16:
      return i
  return -1

proc nextTrigger*(sched: CronSchedule, afterEpoch: int64): int64 =
  if sched.secMask == 0'u64 or sched.minMask == 0'u64 or sched.hourMask == 0'u32 or sched.monthMask == 0'u16:
    return -1'i64
  var dt = fromEpoch(afterEpoch + 1'i64)
  let maxYear = dt.year + 12

  while dt.year <= maxYear:
    let nm = nextSetBit16(sched.monthMask, dt.month, 12)
    if nm < 0:
      dt.year += 1
      dt.month = 1
      dt.day = 1
      dt.hour = 0
      dt.minute = 0
      dt.second = 0
      continue
    if nm != dt.month:
      dt.month = nm
      dt.day = 1
      dt.hour = 0
      dt.minute = 0
      dt.second = 0

    let dim = daysInMonth(dt.year, dt.month)
    var foundDay = false
    while dt.day <= dim:
      if matchDay(sched, dt.year, dt.month, dt.day):
        foundDay = true
        break
      dt.day += 1
      dt.hour = 0
      dt.minute = 0
      dt.second = 0
    if not foundDay:
      dt.month += 1
      if dt.month > 12:
        dt.year += 1
        dt.month = 1
      dt.day = 1
      dt.hour = 0
      dt.minute = 0
      dt.second = 0
      continue

    let nh = nextSetBit32(sched.hourMask, dt.hour, 23)
    if nh < 0:
      dt.day += 1
      dt.hour = 0
      dt.minute = 0
      dt.second = 0
      continue
    if nh != dt.hour:
      dt.hour = nh
      dt.minute = 0
      dt.second = 0

    let nmin = nextSetBit64(sched.minMask, dt.minute, 59)
    if nmin < 0:
      dt.hour += 1
      if dt.hour >= 24:
        dt.day += 1
        dt.hour = 0
      dt.minute = 0
      dt.second = 0
      continue
    if nmin != dt.minute:
      dt.minute = nmin
      dt.second = 0

    let nsec = nextSetBit64(sched.secMask, dt.second, 59)
    if nsec < 0:
      dt.minute += 1
      if dt.minute >= 60:
        dt.hour += 1
        dt.minute = 0
        if dt.hour >= 24:
          dt.day += 1
          dt.hour = 0
      dt.second = 0
      continue

    dt.second = nsec
    return toEpoch(dt)

  return -1'i64
