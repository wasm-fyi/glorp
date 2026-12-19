{.push checks: off.}

type
  Point2D* = object
    x*, y*: float64

  MatrixChainRes* = object
    minOps*: uint64
    verifiedOps*: uint64
    treeHash*: uint64

  PolyTriRes* = object
    minWeight*: float64
    verifiedWeight*: float64
    triangleCount*: int32
    diagHash*: uint64

proc fnv64*(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc sqrtNr*(x: float64): float64 {.inline.} =
  if x <= 0.0: return 0.0
  var y = if x > 1.0: x * 0.5 else: 1.0
  for _ in 0 ..< 14:
    y = 0.5 * (y + x / y)
  y

# Packed upper-triangular index for 0 <= i <= j < n
proc triIdx*(i, j, n: int): int {.inline.} =
  i * n - (i * (i - 1)) div 2 + (j - i)

proc verifyMatrixParenthesization(dims: seq[uint64], split: seq[int32],
                                  i, j, n: int, h: var uint64): uint64 =
  if i == j:
    h = fnv64(h, uint64(i + 1))
    return 0'u64
  let k = int(split[triIdx(i, j, n)])
  let leftOps = verifyMatrixParenthesization(dims, split, i, k, n, h)
  let rightOps = verifyMatrixParenthesization(dims, split, k + 1, j, n, h)
  let curOps = dims[i] * dims[k + 1] * dims[j + 1]
  h = fnv64(h, uint64(k))
  leftOps + rightOps + curOps

proc solveMatrixChain*(dims: seq[uint64]): MatrixChainRes =
  let n = dims.len - 1
  let sz = (n * (n + 1)) div 2
  var cost = newSeq[uint64](sz)
  var split = newSeq[int32](sz)

  for len in 2 .. n:
    for i in 0 .. (n - len):
      let j = i + len - 1
      let ij = triIdx(i, j, n)
      var best = high(uint64)
      var bestK = int32(i)
      for k in i ..< j:
        let c = cost[triIdx(i, k, n)] + cost[triIdx(k + 1, j, n)] +
                dims[i] * dims[k + 1] * dims[j + 1]
        if c < best:
          best = c
          bestK = int32(k)
      cost[ij] = best
      split[ij] = bestK

  var th = 14695981039346656037'u64
  let verified = verifyMatrixParenthesization(dims, split, 0, n - 1, n, th)
  MatrixChainRes(minOps: cost[triIdx(0, n - 1, n)], verifiedOps: verified, treeHash: th)

proc dist*(a, b: Point2D): float64 {.inline.} =
  let dx = a.x - b.x
  let dy = a.y - b.y
  sqrtNr(dx * dx + dy * dy)

proc collectTriangles(pts: seq[Point2D], split: seq[int32], i, j, n: int,
                      triCount: var int32, sumW: var float64, h: var uint64) =
  if j - i < 2:
    return
  let k = int(split[triIdx(i, j, n)])
  let w = dist(pts[i], pts[k]) + dist(pts[k], pts[j]) + dist(pts[i], pts[j])
  sumW += w
  inc triCount
  h = fnv64(h, uint64(i * 10007 + k * 101 + j))
  collectTriangles(pts, split, i, k, n, triCount, sumW, h)
  collectTriangles(pts, split, k, j, n, triCount, sumW, h)

proc solvePolygonTriangulation*(pts: seq[Point2D]): PolyTriRes =
  let n = pts.len
  let sz = (n * (n + 1)) div 2
  var cost = newSeq[float64](sz)
  var split = newSeq[int32](sz)

  # Precompute pairwise distances for fast DP inner loop
  var dmat = newSeq[float64](n * n)
  for i in 0 ..< n:
    for j in i + 1 ..< n:
      let d = dist(pts[i], pts[j])
      dmat[i * n + j] = d
      dmat[j * n + i] = d

  for gap in 2 ..< n:
    for i in 0 ..< (n - gap):
      let j = i + gap
      let ij = triIdx(i, j, n)
      let dij = dmat[i * n + j]
      var best = 1.0e300
      var bestK = int32(i + 1)
      for k in (i + 1) ..< j:
        let c = cost[triIdx(i, k, n)] + cost[triIdx(k, j, n)] +
                dmat[i * n + k] + dmat[k * n + j] + dij
        if c < best:
          best = c
          bestK = int32(k)
      cost[ij] = best
      split[ij] = bestK

  var triCount = 0'i32
  var sumW = 0.0
  var dh = 14695981039346656037'u64
  collectTriangles(pts, split, 0, n - 1, n, triCount, sumW, dh)
  PolyTriRes(
    minWeight: cost[triIdx(0, n - 1, n)],
    verifiedWeight: sumW,
    triangleCount: triCount,
    diagHash: dh
  )

# Yao O(n^2) Quadrangle-Inequality Interval DP:
# Given monotone prefix weights satisfying the quadrangle inequality
# w(a, c) + w(b, d) <= w(a, d) + w(b, c) for a <= b <= c <= d,
# optimal splits satisfy s[i, j-1] <= s[i, j] <= s[i+1, j].
proc solveQuadrangleYaoDP*(weights: seq[int64], useYao: bool): tuple[cost: int64, splitHash: uint64] =
  let n = weights.len
  var pref = newSeq[int64](n + 1)
  for i in 0 ..< n:
    pref[i + 1] = pref[i] + weights[i]

  let sz = (n * (n + 1)) div 2
  var dp = newSeq[int64](sz)
  var split = newSeq[int32](sz)

  for i in 0 ..< n:
    dp[triIdx(i, i, n)] = 0
    split[triIdx(i, i, n)] = int32(i)

  for len in 2 .. n:
    for i in 0 .. (n - len):
      let j = i + len - 1
      let ij = triIdx(i, j, n)
      let wIJ = pref[j + 1] - pref[i]
      let lo = if useYao and len > 2: int(split[triIdx(i, j - 1, n)]) else: i
      let hi = if useYao and len > 2: min(j - 1, int(split[triIdx(i + 1, j, n)])) else: j - 1
      var best = high(int64)
      var bestK = int32(lo)
      for k in lo .. hi:
        let c = dp[triIdx(i, k, n)] + dp[triIdx(k + 1, j, n)] + wIJ
        if c < best:
          best = c
          bestK = int32(k)
      dp[ij] = best
      split[ij] = bestK

  var sh = 14695981039346656037'u64
  for i in 0 ..< n:
    for j in i + 1 ..< n:
      sh = fnv64(sh, uint64(split[triIdx(i, j, n)]))
  (dp[triIdx(0, n - 1, n)], sh)
