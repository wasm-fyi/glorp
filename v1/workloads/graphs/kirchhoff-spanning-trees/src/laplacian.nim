{.push checks: off.}

import mathdet

const
  MaxN* = 96

type
  LaplacianMatrix* = object
    n*: int32
    data*: array[MaxN * MaxN, int64]

proc clear*(lap: var LaplacianMatrix, n: int32) =
  lap.n = n
  for i in 0 ..< n * n:
    lap.data[i] = 0

proc addUndirectedEdge*(lap: var LaplacianMatrix, u, v: int32, w: int64 = 1) {.inline.} =
  if u == v or w == 0: return
  let n = lap.n
  lap.data[u * n + u] += w
  lap.data[v * n + v] += w
  lap.data[u * n + v] -= w
  lap.data[v * n + u] -= w

proc buildCompleteGraph*(lap: var LaplacianMatrix, n: int32) =
  clear(lap, n)
  for u in 0 ..< n:
    for v in (u + 1) ..< n:
      addUndirectedEdge(lap, u, v, 1)

proc buildPetersenGraph*(lap: var LaplacianMatrix) =
  clear(lap, 10)
  # Outer 5-cycle: 0-1-2-3-4-0
  for i in 0 ..< 5'i32:
    addUndirectedEdge(lap, i, (i + 1) mod 5, 1)
    # Spokes: i <-> i+5
    addUndirectedEdge(lap, i, i + 5, 1)
    # Inner pentagram: 5-7-9-6-8-5
    addUndirectedEdge(lap, 5 + i, 5 + ((i + 2) mod 5), 1)

proc buildGridGraph*(lap: var LaplacianMatrix, rows, cols: int32) =
  let n = rows * cols
  clear(lap, n)
  for r in 0 ..< rows:
    for c in 0 ..< cols:
      let u = r * cols + c
      if c + 1 < cols:
        addUndirectedEdge(lap, u, u + 1, 1)
      if r + 1 < rows:
        addUndirectedEdge(lap, u, u + cols, 1)

proc buildRandomMultigraph*(lap: var LaplacianMatrix, n: int32, extraEdges: int32, maxMult: int64, seed: uint64) =
  clear(lap, n)
  var rng = seed
  # Spanning tree backbone so graph is guaranteed connected
  for v in 1 ..< n:
    let u = int32(splitmix64(rng) mod uint64(v))
    let w = 1 + int64(splitmix64(rng) mod uint64(maxMult))
    addUndirectedEdge(lap, u, v, w)

  for e in 0 ..< extraEdges:
    let u = int32(splitmix64(rng) mod uint64(n))
    let v = int32(splitmix64(rng) mod uint64(n))
    if u != v:
      let w = 1 + int64(splitmix64(rng) mod uint64(maxMult))
      addUndirectedEdge(lap, u, v, w)

proc buildBarbellPlusBridges*(lap: var LaplacianMatrix, n: int32, seed: uint64) =
  clear(lap, n)
  var rng = seed
  let half = n div 2
  # Two dense halves with sparse weighted bridges
  for u in 0 ..< half:
    for k in 0 ..< 6:
      let v = int32(splitmix64(rng) mod uint64(half))
      addUndirectedEdge(lap, u, v, 1)
  for u in half ..< n:
    for k in 0 ..< 6:
      let v = half + int32(splitmix64(rng) mod uint64(n - half))
      addUndirectedEdge(lap, u, v, 1)
  # Ensure both halves are internally connected
  for u in 0 ..< half - 1:
    addUndirectedEdge(lap, u, u + 1, 1)
  for u in half ..< n - 1:
    addUndirectedEdge(lap, u, u + 1, 1)
  # Bridges
  for b in 0 ..< 4:
    let u = int32(splitmix64(rng) mod uint64(half))
    let v = half + int32(splitmix64(rng) mod uint64(n - half))
    addUndirectedEdge(lap, u, v, 1 + int64(b))
