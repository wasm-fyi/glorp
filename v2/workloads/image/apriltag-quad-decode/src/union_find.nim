import tag36h11

const
  DecPixels* = DecW * DecH
  MaxPts* = 2400
  MaxClusters* = 48

type
  UnionFind* = object
    parent*: array[DecPixels, int32]
    size*: array[DecPixels, int32]

  EdgePt* = object
    x*: float32
    y*: float32
    gx*: int16
    gy*: int16

  Cluster* = object
    key*: uint64
    startIdx*: int32
    count*: int32

  ClusterSet* = object
    pts*: array[MaxPts, EdgePt]
    numPts*: int32
    clusters*: array[MaxClusters, Cluster]
    numClusters*: int32

proc ufInit*(uf: var UnionFind) =
  for i in 0 ..< DecPixels:
    uf.parent[i] = int32(i)
    uf.size[i] = 1'i32

proc ufFind*(uf: var UnionFind; idx: int32): int32 {.inline.} =
  var x = idx
  while uf.parent[x] != x:
    uf.parent[x] = uf.parent[uf.parent[x]]
    x = uf.parent[x]
  result = x

proc ufUnion*(uf: var UnionFind; a, b: int32) {.inline.} =
  var ra = ufFind(uf, a)
  var rb = ufFind(uf, b)
  if ra == rb: return
  if uf.size[ra] < uf.size[rb]:
    let tmp = ra
    ra = rb
    rb = tmp
  uf.parent[rb] = ra
  uf.size[ra] += uf.size[rb]

proc connectedComponents*(thresh: openArray[uint8]; uf: var UnionFind) =
  ufInit(uf)
  for y in 0 ..< DecH:
    for x in 0 ..< DecW:
      let idx = int32(y * DecW + x)
      let v = thresh[idx]
      if v == 127'u8: continue
      if x + 1 < DecW and thresh[idx + 1] == v:
        ufUnion(uf, idx, idx + 1'i32)
      if y + 1 < DecH:
        if thresh[idx + int32(DecW)] == v:
          ufUnion(uf, idx, idx + int32(DecW))
        if x > 0 and thresh[idx + int32(DecW) - 1] == v:
          ufUnion(uf, idx, idx + int32(DecW) - 1'i32)
        if x + 1 < DecW and thresh[idx + int32(DecW) + 1] == v:
          ufUnion(uf, idx, idx + int32(DecW) + 1'i32)

proc extractGradientClusters*(gray: openArray[uint8];
                              thresh: openArray[uint8];
                              uf: var UnionFind;
                              cs: var ClusterSet) =
  var rawPts: array[MaxPts, EdgePt]
  var rawKeys: array[MaxPts, uint64]
  var rawCount: int32 = 0

  for y in 1 ..< DecH - 1:
    for x in 1 ..< DecW - 1:
      let idx = int32(y * DecW + x)
      let v0 = thresh[idx]
      if v0 == 127'u8: continue
      let r0 = ufFind(uf, idx)

      # Check right and down neighbors for black-white boundary
      let neighbors = [idx + 1'i32, idx + int32(DecW)]
      let nxOff = [1'i32, 0'i32]
      let nyOff = [0'i32, 1'i32]
      for k in 0 ..< 2:
        let nb = neighbors[k]
        let v1 = thresh[nb]
        if v1 == 127'u8 or v1 == v0: continue
        let r1 = ufFind(uf, nb)
        if uf.size[r0] < 12 or uf.size[r1] < 12: continue
        if rawCount >= MaxPts: break

        let loR = if r0 < r1: r0 else: r1
        let hiR = if r0 < r1: r1 else: r0
        let key = (uint64(loR) shl 32) or uint64(hiR)

        # Sobel-like gradient from grayscale decimated image
        let gx = int16(int32(gray[idx + 1]) - int32(gray[idx - 1]))
        let gy = int16(int32(gray[idx + int32(DecW)]) - int32(gray[idx - int32(DecW)]))
        rawPts[rawCount] = EdgePt(
          x: float32(x) + 0.5'f32 * float32(nxOff[k]),
          y: float32(y) + 0.5'f32 * float32(nyOff[k]),
          gx: gx,
          gy: gy
        )
        rawKeys[rawCount] = key
        rawCount += 1'i32

  # Group points by (r0, r1) key into contiguous clusters
  cs.numPts = 0
  cs.numClusters = 0
  var used: array[MaxPts, bool]
  for i in 0 ..< rawCount:
    if used[i]: continue
    let key = rawKeys[i]
    # Count size of this cluster first
    var cnt: int32 = 0
    for j in i ..< rawCount:
      if not used[j] and rawKeys[j] == key:
        cnt += 1'i32
    if cnt >= 20 and cnt <= 600 and cs.numClusters < MaxClusters and cs.numPts + cnt <= MaxPts:
      let start = cs.numPts
      for j in i ..< rawCount:
        if not used[j] and rawKeys[j] == key:
          used[j] = true
          cs.pts[cs.numPts] = rawPts[j]
          cs.numPts += 1'i32
      cs.clusters[cs.numClusters] = Cluster(key: key, startIdx: start, count: cnt)
      cs.numClusters += 1'i32
    else:
      for j in i ..< rawCount:
        if rawKeys[j] == key:
          used[j] = true
