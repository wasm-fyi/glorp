{.push checks: off.}

const
  MAX_N* = 1024
  TREE_SIZE* = MAX_N * 4
  INF_VAL* = 9000000000000000000'i64

type
  QueryRes* = object
    sumVal*: int64
    minVal*: int64
    maxVal*: int64

  SegTree* = object
    n*: int
    sumVal*: array[TREE_SIZE, int64]
    minVal*: array[TREE_SIZE, int64]
    maxVal*: array[TREE_SIZE, int64]
    lazyMul*: array[TREE_SIZE, int64]
    lazyAdd*: array[TREE_SIZE, int64]
    hasLazy*: array[TREE_SIZE, bool]

proc pullUp(t: var SegTree; idx: int) {.inline.} =
  let lc = idx shl 1
  let rc = lc or 1
  t.sumVal[idx] = t.sumVal[lc] + t.sumVal[rc]
  t.minVal[idx] = if t.minVal[lc] < t.minVal[rc]: t.minVal[lc] else: t.minVal[rc]
  t.maxVal[idx] = if t.maxVal[lc] > t.maxVal[rc]: t.maxVal[lc] else: t.maxVal[rc]

proc applyTag(t: var SegTree; idx, l, r: int; mul, add: int64) {.inline.} =
  let span = int64(r - l + 1)
  let oldMin = t.minVal[idx]
  let oldMax = t.maxVal[idx]
  t.sumVal[idx] = mul * t.sumVal[idx] + add * span
  if mul >= 0'i64:
    t.minVal[idx] = mul * oldMin + add
    t.maxVal[idx] = mul * oldMax + add
  else:
    t.minVal[idx] = mul * oldMax + add
    t.maxVal[idx] = mul * oldMin + add
  t.lazyMul[idx] = mul * t.lazyMul[idx]
  t.lazyAdd[idx] = mul * t.lazyAdd[idx] + add
  t.hasLazy[idx] = true

proc pushDown(t: var SegTree; idx, l, r: int) {.inline.} =
  if not t.hasLazy[idx] or l == r:
    t.hasLazy[idx] = false
    t.lazyMul[idx] = 1'i64
    t.lazyAdd[idx] = 0'i64
    return
  let mid = (l + r) shr 1
  let lc = idx shl 1
  let rc = lc or 1
  let mul = t.lazyMul[idx]
  let add = t.lazyAdd[idx]
  t.applyTag(lc, l, mid, mul, add)
  t.applyTag(rc, mid + 1, r, mul, add)
  t.lazyMul[idx] = 1'i64
  t.lazyAdd[idx] = 0'i64
  t.hasLazy[idx] = false

proc buildRec(t: var SegTree; idx, l, r: int; initVals: openArray[int64]) =
  t.lazyMul[idx] = 1'i64
  t.lazyAdd[idx] = 0'i64
  t.hasLazy[idx] = false
  if l == r:
    let v = initVals[l]
    t.sumVal[idx] = v
    t.minVal[idx] = v
    t.maxVal[idx] = v
    return
  let mid = (l + r) shr 1
  t.buildRec(idx shl 1, l, mid, initVals)
  t.buildRec((idx shl 1) or 1, mid + 1, r, initVals)
  t.pullUp(idx)

proc build*(t: var SegTree; initVals: openArray[int64]) =
  t.n = initVals.len
  if t.n > 0:
    t.buildRec(1, 0, t.n - 1, initVals)

proc updateRec(t: var SegTree; idx, l, r, ql, qr: int; mul, add: int64) =
  if ql <= l and r <= qr:
    t.applyTag(idx, l, r, mul, add)
    return
  t.pushDown(idx, l, r)
  let mid = (l + r) shr 1
  if ql <= mid:
    t.updateRec(idx shl 1, l, mid, ql, qr, mul, add)
  if qr > mid:
    t.updateRec((idx shl 1) or 1, mid + 1, r, ql, qr, mul, add)
  t.pullUp(idx)

proc rangeAffine*(t: var SegTree; ql, qr: int; mul, add: int64) =
  if ql <= qr and ql >= 0 and qr < t.n:
    t.updateRec(1, 0, t.n - 1, ql, qr, mul, add)

proc queryRec(t: var SegTree; idx, l, r, ql, qr: int): QueryRes =
  if ql <= l and r <= qr:
    return QueryRes(sumVal: t.sumVal[idx], minVal: t.minVal[idx], maxVal: t.maxVal[idx])
  t.pushDown(idx, l, r)
  let mid = (l + r) shr 1
  var res = QueryRes(sumVal: 0'i64, minVal: INF_VAL, maxVal: -INF_VAL)
  if ql <= mid:
    let lr = t.queryRec(idx shl 1, l, mid, ql, qr)
    res.sumVal += lr.sumVal
    if lr.minVal < res.minVal: res.minVal = lr.minVal
    if lr.maxVal > res.maxVal: res.maxVal = lr.maxVal
  if qr > mid:
    let rr = t.queryRec((idx shl 1) or 1, mid + 1, r, ql, qr)
    res.sumVal += rr.sumVal
    if rr.minVal < res.minVal: res.minVal = rr.minVal
    if rr.maxVal > res.maxVal: res.maxVal = rr.maxVal
  res

proc rangeQuery*(t: var SegTree; ql, qr: int): QueryRes =
  if ql > qr or ql < 0 or qr >= t.n:
    return QueryRes(sumVal: 0'i64, minVal: 0'i64, maxVal: 0'i64)
  t.queryRec(1, 0, t.n - 1, ql, qr)
