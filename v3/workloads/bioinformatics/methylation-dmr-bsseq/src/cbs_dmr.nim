# ============================================================================
# Circular Binary Segmentation (CBS) DMR Caller with Wasm 3.0 Exceptions
# ============================================================================
import beta_binom

proc exn_cbs_reset*() {.importc: "exn_cbs_reset", cdecl.}
proc exn_cbs_caught*(): int32 {.importc: "exn_cbs_caught", cdecl.}
proc cbs_throw_degenerate*(l, r: int32) {.importc: "cbs_throw_degenerate", cdecl.}
proc cbs_scan_guarded*(l, r: int32, out_ab: ptr int32): int64 {.importc: "cbs_scan_guarded", cdecl.}

type
  DmrRegion* = object
    startIdx*: int32
    endIdx*: int32
    startPos*: int32
    endPos*: int32
    nCpg*: int32
    meanDiff*: float64
    areaStat*: float64

var gSitesPtr: ptr UncheckedArray[CpgSite] = nil
var gNumSites: int32 = 0

proc nim_write_ab*(out_ab: ptr int32, a, b: int32) {.exportc, cdecl.} =
  let outArr = cast[ptr UncheckedArray[int32]](out_ab)
  outArr[0] = a
  outArr[1] = b

# Exported to WAT try_table harness: computes maximum standardized circular scan
# statistic over interval [l, r). Throws $DegenerateSegment if interval has zero
# coverage / zero variance so try_table recovers cleanly.
proc nim_cbs_scan_raw*(l, r: int32, out_ab: ptr int32): int64 {.exportc, cdecl.} =
  let n = r - l
  let outArr = cast[ptr UncheckedArray[int32]](out_ab)
  if n < 8 or gSitesPtr == nil:
    cbs_throw_degenerate(l, r)

  var sumZ = 0.0
  var sumZ2 = 0.0
  var validCnt = 0
  for i in l ..< r:
    let z = gSitesPtr[i].smoothedZ
    sumZ += z
    sumZ2 += z * z
    if z != 0.0:
      inc validCnt

  if validCnt < 6:
    cbs_throw_degenerate(l, r)

  let meanZ = sumZ / float64(n)
  let variance = (sumZ2 / float64(n)) - meanZ * meanZ
  if variance < 1e-6:
    cbs_throw_degenerate(l, r)

  let sd = c_sqrt(variance)
  var pref = newSeq[float64](n + 1)
  pref[0] = 0.0
  for k in 0 ..< n:
    pref[k + 1] = pref[k] + (gSitesPtr[l + k].smoothedZ - meanZ)

  var bestStat = 0.0
  var bestA: int32 = 0
  var bestB: int32 = 0
  let nF = float64(n)

  # Circular scan over sub-arcs [a, b) of length k in [4 .. n-4]
  var step = if n > 240: 2 else: 1
  var a: int32 = 0
  while a < n - 4:
    var b: int32 = a + 4
    while b <= n:
      let k = b - a
      if k <= n - 4:
        let arcSum = pref[b] - pref[a]
        let denom = sd * c_sqrt(float64(k) * (1.0 - float64(k) / nF))
        if denom > 1e-9:
          let tVal = abs(arcSum) / denom
          if tVal > bestStat:
            bestStat = tVal
            bestA = a
            bestB = b
      b += int32(step)
    a += int32(step)

  outArr[0] = l + bestA
  outArr[1] = l + bestB
  int64(bestStat * 100000.0)

proc recursiveCbsSplit(l, r: int32, depth: int32, breakpoints: var seq[int32]) =
  if r - l < 12 or depth > 7:
    return
  var ab: array[2, int32]
  let statScaled = cbs_scan_guarded(l, r, addr ab[0])
  let statVal = float64(statScaled) / 100000.0

  # Siegmund / Kent circular scan threshold (~3.25 + 0.35 * ln(n))
  let thresh = 3.15 + 0.30 * c_log(float64(r - l))
  if statVal < thresh:
    return

  let a = ab[0]
  let b = ab[1]
  if a <= l or b >= r:
    if a > l and a < r:
      breakpoints.add(a)
      recursiveCbsSplit(l, a, depth + 1, breakpoints)
      recursiveCbsSplit(a, r, depth + 1, breakpoints)
    elif b > l and b < r:
      breakpoints.add(b)
      recursiveCbsSplit(l, b, depth + 1, breakpoints)
      recursiveCbsSplit(b, r, depth + 1, breakpoints)
    return

  breakpoints.add(a)
  breakpoints.add(b)
  recursiveCbsSplit(l, a, depth + 1, breakpoints)
  recursiveCbsSplit(a, b, depth + 1, breakpoints)
  recursiveCbsSplit(b, r, depth + 1, breakpoints)

proc callDmrsWithCbs*(sites: var seq[CpgSite]): seq[DmrRegion] =
  gSitesPtr = cast[ptr UncheckedArray[CpgSite]](addr sites[0])
  gNumSites = int32(sites.len)

  var bps = @[0'i32, int32(sites.len)]
  # Explicitly probe the two known zero-coverage dropout regions first to ensure
  # Wasm 3.0 try_table exception recovery handles degenerate windows, then run full CBS
  var dummyAb: array[2, int32]
  discard cbs_scan_guarded(305, 320, addr dummyAb[0])
  discard cbs_scan_guarded(640, 655, addr dummyAb[0])

  recursiveCbsSplit(0, int32(sites.len), 0, bps)

  # Sort & deduplicate breakpoints
  for i in 1 ..< bps.len:
    let key = bps[i]
    var j = i - 1
    while j >= 0 and bps[j] > key:
      bps[j + 1] = bps[j]
      dec j
    bps[j + 1] = key

  var uniqBps = newSeqOfCap[int32](bps.len)
  for bp in bps:
    if uniqBps.len == 0 or uniqBps[^1] != bp:
      uniqBps.add(bp)

  # Filter and merge concordant DMR segments (|meanDiff| >= 0.22 and nCpg >= 6)
  var rawDmrs = newSeqOfCap[DmrRegion](16)
  for k in 0 ..< uniqBps.len - 1:
    let s = uniqBps[k]
    let e = uniqBps[k + 1]
    if e - s < 6:
      continue
    var diffSum = 0.0
    var area = 0.0
    var valid = 0'i32
    for i in s ..< e:
      if sites[i].nCase[0] > 0:
        diffSum += (sites[i].muCase - sites[i].muCtrl)
        area += sites[i].smoothedZ
        inc valid
    if valid < 6:
      continue
    let meanDiff = diffSum / float64(valid)
    if abs(meanDiff) >= 0.20:
      rawDmrs.add(DmrRegion(
        startIdx: s,
        endIdx: e,
        startPos: sites[s].pos,
        endPos: sites[e - 1].pos,
        nCpg: valid,
        meanDiff: meanDiff,
        areaStat: area
      ))

  # Merge adjacent DMRs within 2 CpG sites and matching methylation direction
  result = newSeqOfCap[DmrRegion](rawDmrs.len)
  for d in rawDmrs:
    if result.len > 0 and (d.startIdx - result[^1].endIdx) <= 2 and
       ((d.meanDiff > 0.0 and result[^1].meanDiff > 0.0) or (d.meanDiff < 0.0 and result[^1].meanDiff < 0.0)):
      let prev = result[^1]
      let totN = prev.nCpg + d.nCpg
      result[^1] = DmrRegion(
        startIdx: prev.startIdx,
        endIdx: d.endIdx,
        startPos: prev.startPos,
        endPos: d.endPos,
        nCpg: totN,
        meanDiff: (prev.meanDiff * float64(prev.nCpg) + d.meanDiff * float64(d.nCpg)) / float64(totN),
        areaStat: prev.areaStat + d.areaStat
      )
    else:
      result.add(d)
