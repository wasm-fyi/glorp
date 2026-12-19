{.push checks: off.}

type
  ClusterDisjointSet* = object
    n*: int
    parent*: seq[int32]
    rank*: seq[uint8]
    rootToCluster*: seq[int32]
    clusterSize*: seq[int32]
    numClusters*: int

proc initDisjointSet*(n: int): ClusterDisjointSet =
  result.n = n
  result.parent = newSeq[int32](n)
  result.rank = newSeq[uint8](n)
  result.rootToCluster = newSeq[int32](n)
  result.clusterSize = newSeq[int32](n)
  result.numClusters = n

proc reset*(ds: var ClusterDisjointSet) {.inline.} =
  for i in 0 ..< ds.n:
    ds.parent[i] = int32(i)
    ds.rank[i] = 0'u8
    ds.rootToCluster[i] = -1'i32
    ds.clusterSize[i] = 0'i32
  ds.numClusters = 0

proc find*(ds: var ClusterDisjointSet, x: int32): int32 {.inline.} =
  var cur = x
  while ds.parent[cur] != cur:
    let p = ds.parent[cur]
    ds.parent[cur] = ds.parent[p]
    cur = p
  result = cur

proc unite*(ds: var ClusterDisjointSet, a, b: int32) {.inline.} =
  var ra = ds.find(a)
  var rb = ds.find(b)
  if ra == rb:
    return
  if ds.rank[ra] < ds.rank[rb]:
    let tmp = ra
    ra = rb
    rb = tmp
  ds.parent[rb] = ra
  if ds.rank[ra] == ds.rank[rb]:
    inc ds.rank[ra]

# Relabels connected components into dense canonical cluster IDs 0 ..< numClusters
# and returns (largestClusterSize, sumOfClusterSizesSq).
proc relabelClusters*(ds: var ClusterDisjointSet, siteLabels: var seq[int32]): (int, float64) =
  var cid = 0'i32
  for i in 0 ..< ds.n:
    let r = ds.find(int32(i))
    var lbl = ds.rootToCluster[r]
    if lbl < 0:
      lbl = cid
      ds.rootToCluster[r] = lbl
      ds.clusterSize[lbl] = 0
      inc cid
    siteLabels[i] = lbl
    inc ds.clusterSize[lbl]
  ds.numClusters = int(cid)

  var maxSz = 0
  var sumSq = 0.0
  for c in 0 ..< ds.numClusters:
    let sz = int(ds.clusterSize[c])
    if sz > maxSz:
      maxSz = sz
    let fsz = float64(sz)
    sumSq += fsz * fsz
  result = (maxSz, sumSq)
