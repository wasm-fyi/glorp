{.push checks: off.}

const
  MAX_TRIPLES* = 8192
  FENCE_STRIDE* = 16
  MAX_FENCES* = (MAX_TRIPLES div FENCE_STRIDE) + 2

type
  PermOrder* = enum
    poSPO = 0
    poPOS = 1
    poOSP = 2

  PermTriple* = object
    k0*: uint32
    k1*: uint32
    k2*: uint32

  TripleRange* = object
    lo*: int32
    hi*: int32

  PermIndex* = object
    data*: array[MAX_TRIPLES, PermTriple]
    fences*: array[MAX_FENCES, PermTriple]
    len*: int32
    fenceCount*: int32

  TripleStore* = object
    spo*: PermIndex
    pos*: PermIndex
    osp*: PermIndex
    scratch*: array[MAX_TRIPLES, PermTriple]
    rawCount*: int32
    uniqueCount*: int32

proc cmpPerm(a, b: PermTriple): int32 {.inline.} =
  if a.k0 != b.k0:
    return if a.k0 < b.k0: -1'i32 else: 1'i32
  if a.k1 != b.k1:
    return if a.k1 < b.k1: -1'i32 else: 1'i32
  if a.k2 != b.k2:
    return if a.k2 < b.k2: -1'i32 else: 1'i32
  0'i32

proc initStore*(ts: var TripleStore) =
  ts.spo.len = 0'i32
  ts.pos.len = 0'i32
  ts.osp.len = 0'i32
  ts.spo.fenceCount = 0'i32
  ts.pos.fenceCount = 0'i32
  ts.osp.fenceCount = 0'i32
  ts.rawCount = 0'i32
  ts.uniqueCount = 0'i32

proc addTriple*(ts: var TripleStore, s, p, o: uint32) =
  if ts.rawCount >= int32(MAX_TRIPLES):
    return
  let n = ts.rawCount
  ts.spo.data[n] = PermTriple(k0: s, k1: p, k2: o)
  ts.pos.data[n] = PermTriple(k0: p, k1: o, k2: s)
  ts.osp.data[n] = PermTriple(k0: o, k1: s, k2: p)
  ts.rawCount = n + 1'i32
  ts.spo.len = ts.rawCount
  ts.pos.len = ts.rawCount
  ts.osp.len = ts.rawCount

proc sortAndDedupIndex(idx: var PermIndex, scratch: var array[MAX_TRIPLES, PermTriple]) =
  let n = idx.len
  if n <= 1'i32:
    if n == 1'i32:
      idx.fences[0] = idx.data[0]
      idx.fenceCount = 1'i32
    return

  # Bottom-up iterative merge sort (zero recursion, O(N log N))
  var width = 1'i32
  var fromScratch = false
  while width < n:
    var left = 0'i32
    while left < n:
      let mid = if left + width < n: left + width else: n
      let right = if left + 2 * width < n: left + 2 * width else: n
      var i = left
      var j = mid
      var k = left
      if not fromScratch:
        while i < mid and j < right:
          if cmpPerm(idx.data[i], idx.data[j]) <= 0'i32:
            scratch[k] = idx.data[i]
            i += 1'i32
          else:
            scratch[k] = idx.data[j]
            j += 1'i32
          k += 1'i32
        while i < mid:
          scratch[k] = idx.data[i]
          i += 1'i32
          k += 1'i32
        while j < right:
          scratch[k] = idx.data[j]
          j += 1'i32
          k += 1'i32
      else:
        while i < mid and j < right:
          if cmpPerm(scratch[i], scratch[j]) <= 0'i32:
            idx.data[k] = scratch[i]
            i += 1'i32
          else:
            idx.data[k] = scratch[j]
            j += 1'i32
          k += 1'i32
        while i < mid:
          idx.data[k] = scratch[i]
          i += 1'i32
          k += 1'i32
        while j < right:
          idx.data[k] = scratch[j]
          j += 1'i32
          k += 1'i32
      left += 2'i32 * width
    fromScratch = not fromScratch
    width *= 2'i32

  if fromScratch:
    for i in 0'i32 ..< n:
      idx.data[i] = scratch[i]

  # Deduplicate sorted entries in-place
  var outLen = 1'i32
  for i in 1'i32 ..< n:
    if cmpPerm(idx.data[i], idx.data[outLen - 1'i32]) != 0'i32:
      idx.data[outLen] = idx.data[i]
      outLen += 1'i32
  idx.len = outLen

  # Build B-sorted block fence pointers every FENCE_STRIDE entries
  var fc = 0'i32
  var pos = 0'i32
  while pos < outLen:
    idx.fences[fc] = idx.data[pos]
    fc += 1'i32
    pos += int32(FENCE_STRIDE)
  idx.fenceCount = fc

proc buildIndexes*(ts: var TripleStore): bool =
  sortAndDedupIndex(ts.spo, ts.scratch)
  sortAndDedupIndex(ts.pos, ts.scratch)
  sortAndDedupIndex(ts.osp, ts.scratch)
  if ts.spo.len != ts.pos.len or ts.spo.len != ts.osp.len:
    return false
  ts.uniqueCount = ts.spo.len
  true

# Fence-accelerated binary search for first index >= key
proc lowerBound1*(idx: PermIndex, k0: uint32): int32 =
  if idx.len == 0'i32:
    return 0'i32
  # Coarse fence search
  var fLo = 0'i32
  var fHi = idx.fenceCount
  while fLo < fHi:
    let mid = (fLo + fHi) shr 1
    if idx.fences[mid].k0 < k0:
      fLo = mid + 1'i32
    else:
      fHi = mid
  var lo = if fLo > 0'i32: (fLo - 1'i32) * int32(FENCE_STRIDE) else: 0'i32
  var hi = if fLo * int32(FENCE_STRIDE) < idx.len: fLo * int32(FENCE_STRIDE) + 1'i32 else: idx.len
  if hi > idx.len: hi = idx.len
  while lo < hi:
    let mid = (lo + hi) shr 1
    if idx.data[mid].k0 < k0:
      lo = mid + 1'i32
    else:
      hi = mid
  lo

proc upperBound1*(idx: PermIndex, k0: uint32): int32 =
  var lo = lowerBound1(idx, k0)
  var hi = idx.len
  while lo < hi:
    let mid = (lo + hi) shr 1
    if idx.data[mid].k0 <= k0:
      lo = mid + 1'i32
    else:
      hi = mid
  lo

proc range1*(idx: PermIndex, k0: uint32): TripleRange {.inline.} =
  let lo = lowerBound1(idx, k0)
  let hi = upperBound1(idx, k0)
  TripleRange(lo: lo, hi: hi)

proc range2*(idx: PermIndex, k0, k1: uint32): TripleRange =
  let r1 = range1(idx, k0)
  var lo = r1.lo
  var hi = r1.hi
  while lo < hi:
    let mid = (lo + hi) shr 1
    if idx.data[mid].k1 < k1:
      lo = mid + 1'i32
    else:
      hi = mid
  let start = lo
  hi = r1.hi
  while lo < hi:
    let mid = (lo + hi) shr 1
    if idx.data[mid].k1 <= k1:
      lo = mid + 1'i32
    else:
      hi = mid
  TripleRange(lo: start, hi: lo)

proc containsTriple*(ts: TripleStore, s, p, o: uint32): bool =
  let r = range2(ts.spo, s, p)
  var lo = r.lo
  var hi = r.hi
  while lo < hi:
    let mid = (lo + hi) shr 1
    let v = ts.spo.data[mid].k2
    if v < o:
      lo = mid + 1'i32
    elif v > o:
      hi = mid
    else:
      return true
  false
