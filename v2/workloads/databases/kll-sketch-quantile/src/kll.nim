proc kll_simd_count_le_f32(data: ptr float32, n: uint32, pivot: float32): uint32 {.importc.}

const MinK = 8

type
  KllSketch* = object
    k*: int
    n*: uint64
    minVal*: float32
    maxVal*: float32
    levels*: seq[seq[float32]]
    isSorted*: seq[bool]
    rng*: uint64

proc nextCoin(s: var uint64): int {.inline.} =
  var x = s
  x = x xor (x shl 13)
  x = x xor (x shr 7)
  x = x xor (x shl 17)
  s = x
  int(x and 1'u64)

proc newKllSketch*(k: int, seed: uint64): KllSketch =
  result.k = k
  result.n = 0'u64
  result.minVal = 1.0e30'f32
  result.maxVal = -1.0e30'f32
  result.levels = @[newSeqOfCap[float32](k + 4)]
  result.isSorted = @[true]
  result.rng = seed

proc levelCapacity*(sk: KllSketch, h: int): int =
  let H = sk.levels.len
  let depth = H - 1 - h
  var cap = float64(sk.k)
  for _ in 0 ..< depth:
    cap = cap * (2.0 / 3.0)
  let c = int(cap + 0.999)
  if c < MinK: MinK else: c

proc sortF32*(arr: var seq[float32]) =
  # Iterative merge/insertion hybrid or quicksort for compact code & O(n log n)
  let n = arr.len
  if n <= 1: return
  if n <= 24:
    for i in 1 ..< n:
      let key = arr[i]
      var j = i - 1
      while j >= 0 and arr[j] > key:
        arr[j + 1] = arr[j]
        dec j
      arr[j + 1] = key
    return
  # Bottom-up iterative merge sort (zero recursion stack risk)
  var tmp = newSeq[float32](n)
  var width = 1
  while width < n:
    var left = 0
    while left < n:
      let mid = min(left + width, n)
      let right = min(left + 2 * width, n)
      var i = left
      var j = mid
      var outIdx = left
      while i < mid and j < right:
        if arr[i] <= arr[j]:
          tmp[outIdx] = arr[i]
          inc i
        else:
          tmp[outIdx] = arr[j]
          inc j
        inc outIdx
      while i < mid:
        tmp[outIdx] = arr[i]
        inc i
        inc outIdx
      while j < right:
        tmp[outIdx] = arr[j]
        inc j
        inc outIdx
      for p in left ..< right:
        arr[p] = tmp[p]
      left += 2 * width
    width = width shl 1

proc compactLevel(sk: var KllSketch, h: int) =
  if not sk.isSorted[h]:
    sortF32(sk.levels[h])
    sk.isSorted[h] = true

  if h + 1 >= sk.levels.len:
    sk.levels.add(newSeqOfCap[float32](sk.k))
    sk.isSorted.add(true)

  let offset = nextCoin(sk.rng)
  let m = sk.levels[h].len
  var idx = offset
  while idx < m:
    sk.levels[h + 1].add(sk.levels[h][idx])
    idx += 2

  # If odd length, carry leftover singleton or drop per parity
  if (m and 1) == 1 and offset == 1:
    # Keep last item at level h so weight stays exact!
    let last = sk.levels[h][m - 1]
    sk.levels[h].setLen(1)
    sk.levels[h][0] = last
    sk.isSorted[h] = true
  else:
    sk.levels[h].setLen(0)
    sk.isSorted[h] = true
  sk.isSorted[h + 1] = false

proc compress*(sk: var KllSketch) =
  var h = 0
  while h < sk.levels.len:
    let cap = sk.levelCapacity(h)
    if sk.levels[h].len >= cap:
      sk.compactLevel(h)
    inc h

proc update*(sk: var KllSketch, val: float32) =
  if sk.n == 0'u64:
    sk.minVal = val
    sk.maxVal = val
  else:
    if val < sk.minVal: sk.minVal = val
    if val > sk.maxVal: sk.maxVal = val
  inc sk.n
  sk.levels[0].add(val)
  sk.isSorted[0] = false
  if sk.levels[0].len >= sk.levelCapacity(0):
    sk.compress()

proc merge*(dst: var KllSketch, src: KllSketch) =
  if src.n == 0'u64: return
  if dst.n == 0'u64:
    dst.minVal = src.minVal
    dst.maxVal = src.maxVal
  else:
    if src.minVal < dst.minVal: dst.minVal = src.minVal
    if src.maxVal > dst.maxVal: dst.maxVal = src.maxVal
  dst.n += src.n
  while dst.levels.len < src.levels.len:
    dst.levels.add(@[])
    dst.isSorted.add(true)
  for h in 0 ..< src.levels.len:
    for v in src.levels[h]:
      dst.levels[h].add(v)
    if src.levels[h].len > 0:
      dst.isSorted[h] = false
  dst.compress()

proc rank*(sk: KllSketch, val: float32): float64 =
  if sk.n == 0'u64: return 0.0
  var weighted = 0'u64
  for h in 0 ..< sk.levels.len:
    let cnt = sk.levels[h].len
    if cnt > 0:
      let le = kll_simd_count_le_f32(unsafeAddr sk.levels[h][0], uint32(cnt), val)
      weighted += uint64(le) shl h
  float64(weighted) / float64(sk.n)

proc quantile*(sk: KllSketch, q: float64): float32 =
  if sk.n == 0'u64: return 0.0'f32
  if q <= 0.0: return sk.minVal
  if q >= 1.0: return sk.maxVal

  type WeightedItem = object
    v: float32
    w: uint64

  var items = newSeqOfCap[WeightedItem](sk.k * 4)
  for h in 0 ..< sk.levels.len:
    let w = 1'u64 shl h
    for x in sk.levels[h]:
      items.add(WeightedItem(v: x, w: w))

  # Sort weighted items by value
  for i in 1 ..< items.len:
    let cur = items[i]
    var j = i - 1
    while j >= 0 and items[j].v > cur.v:
      items[j + 1] = items[j]
      dec j
    items[j + 1] = cur

  let target = uint64(q * float64(sk.n))
  var cum = 0'u64
  for it in items:
    cum += it.w
    if cum >= target:
      return it.v
  sk.maxVal
