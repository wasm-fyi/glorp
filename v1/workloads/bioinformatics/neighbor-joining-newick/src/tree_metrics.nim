{.push checks: off.}

import types

type
  TreeStats* = object
    sse*: float64
    maxPatristic*: float64
    newickLen*: int32

# Computes exact N x N patristic distance matrix over the unrooted NJ tree via iterative stack DFS
proc computePatristicMatrix*(tree: PhyloTree, pat: var DistMatrix) =
  let n = tree.numLeaves
  pat.n = n
  for i in 0 ..< n * n:
    pat.data[i] = 0.0

  var stackNode: array[MAX_NODES, int32]
  var stackParent: array[MAX_NODES, int32]
  var stackDist: array[MAX_NODES, float64]

  for src in 0 ..< n:
    var sp = 0
    stackNode[sp] = src
    stackParent[sp] = -1
    stackDist[sp] = 0.0
    sp += 1

    while sp > 0:
      sp -= 1
      let u = stackNode[sp]
      let p = stackParent[sp]
      let d = stackDist[sp]
      let tid = tree.nodes[u].taxonId
      if tid >= 0:
        pat.data[idx(n, src, tid)] = d

      let deg = tree.nodes[u].degree
      for e in 0 ..< deg:
        let edge = tree.nodes[u].neighbors[e]
        if edge.to != p:
          stackNode[sp] = edge.to
          stackParent[sp] = u
          stackDist[sp] = d + edge.length
          sp += 1

proc appendChar(buf: var array[NEWICK_CAP, uint8], pos: var int32, c: char) {.inline.} =
  if pos < NEWICK_CAP:
    buf[pos] = uint8(c)
    pos += 1

proc appendTaxonLabel(buf: var array[NEWICK_CAP, uint8], pos: var int32, tid: int32) =
  appendChar(buf, pos, 'T')
  let tens = tid div 10
  let ones = tid mod 10
  appendChar(buf, pos, char(ord('0') + tens))
  appendChar(buf, pos, char(ord('0') + ones))

proc appendFixed6(buf: var array[NEWICK_CAP, uint8], pos: var int32, val: float64) =
  var v = val
  if v < 0.0: v = 0.0
  let scaled = int64(v * 1000000.0 + 0.5)
  let whole = scaled div 1000000
  let frac = scaled mod 1000000
  # Write integer part (0..99)
  if whole >= 10:
    appendChar(buf, pos, char(ord('0') + int(whole div 10)))
  appendChar(buf, pos, char(ord('0') + int(whole mod 10)))
  appendChar(buf, pos, '.')
  var div10: int64 = 100000
  for _ in 0 ..< 6:
    let d = (frac div div10) mod 10
    appendChar(buf, pos, char(ord('0') + int(d)))
    div10 = div10 div 10

proc writeSubtree(
  tree: PhyloTree,
  u, parent: int32,
  lenToParent: float64,
  hasLen: bool,
  buf: var array[NEWICK_CAP, uint8],
  pos: var int32
) =
  let tid = tree.nodes[u].taxonId
  if tid >= 0:
    appendTaxonLabel(buf, pos, tid)
  else:
    appendChar(buf, pos, '(')
    var first = true
    let deg = tree.nodes[u].degree
    for e in 0 ..< deg:
      let edge = tree.nodes[u].neighbors[e]
      if edge.to != parent:
        if not first:
          appendChar(buf, pos, ',')
        first = false
        writeSubtree(tree, edge.to, u, edge.length, true, buf, pos)
    appendChar(buf, pos, ')')

  if hasLen:
    appendChar(buf, pos, ':')
    appendFixed6(buf, pos, lenToParent)

# Serializes unrooted tree rooted at internal node adjacent to Taxon 0
proc serializeNewick*(tree: PhyloTree, buf: var array[NEWICK_CAP, uint8]): int32 =
  var pos: int32 = 0
  # Root at the internal neighbor of taxon 0 (or node 0 if n <= 2)
  var rootNode: int32 = 0
  if tree.nodes[0].degree > 0 and tree.nodes[tree.nodes[0].neighbors[0].to].degree > 1:
    rootNode = tree.nodes[0].neighbors[0].to
  writeSubtree(tree, rootNode, -1, 0.0, false, buf, pos)
  appendChar(buf, pos, ';')
  pos

proc evaluateTreeStats*(
  orig: DistMatrix,
  pat: DistMatrix,
  newickLen: int32
): TreeStats =
  let n = orig.n
  var sse = 0.0
  var maxP = 0.0
  for i in 0 ..< n:
    for j in (i + 1) ..< n:
      let d = orig.data[idx(n, i, j)]
      let p = pat.data[idx(n, i, j)]
      let diff = d - p
      sse += diff * diff
      if p > maxP: maxP = p
  TreeStats(sse: sse, maxPatristic: maxP, newickLen: newickLen)

{.pop.}
