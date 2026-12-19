import kruskal_braid

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for _ in 0 ..< 8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  x

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64

  let configs = [
    (21, 21, 100, 0x1111222233334444'u64),
    (33, 33, 60,  0x5555666677778888'u64),
    (49, 49, 35,  0x9999AAAABBBBCCCC'u64)
  ]

  for idx, cfg in configs:
    let (w, ht, braidPct, seed) = cfg
    let n = w * ht
    let res = buildBraidedKruskalMaze(w, ht, braidPct, seed)

    # Check spanning tree & full connectivity invariants
    if res.treeEdges != n - 1:
      return 0xDEAD0000'u64 or uint64(idx)
    if res.reachableCount != n or res.shortestPath <= 0:
      return 0xDEAD1000'u64 or uint64(idx)
    # Euler check: totalHalfDegrees == 2 * (treeEdges + braidEdgesAdded)
    if res.totalHalfDegrees != 2 * (res.treeEdges + res.braidEdgesAdded):
      return 0xDEAD2000'u64 or uint64(idx)
    if braidPct == 100 and res.deadEndsAfter != 0:
      return 0xDEAD3000'u64 or uint64(idx)
    if res.deadEndsAfter >= res.deadEndsBefore:
      return 0xDEAD4000'u64 or uint64(idx)

    h = fnv1a64(h, uint64(res.treeEdges))
    h = fnv1a64(h, uint64(res.braidEdgesAdded))
    h = fnv1a64(h, uint64(res.deadEndsBefore))
    h = fnv1a64(h, uint64(res.deadEndsAfter))
    h = fnv1a64(h, uint64(res.shortestPath))
    for c in res.cells:
      h = (h xor uint64(c)) * 1099511628211'u64

  h
