import phylo

proc glorp_heap_reset() {.importc.}

var
  gWs: PhyloWorkspace

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  var h = 14695981039346656037'u64
  let taxaCounts = [32, 40, 48]

  for idx, nTaxa in taxaCounts:
    let seed = 0x9182736455AABBCC'u64 xor (uint64(idx + 1) * 0x9E3779B97F4A7C15'u64)
    generateEvolvingMsa(gWs, nTaxa, seed)
    computeJukesCantorMatrix(gWs, nTaxa)
    buildUpgmaTree(gWs, nTaxa)

    let cophR = copheneticCorrelation(gWs, nTaxa)
    if cophR < 0.70 or cophR > 1.0001:
      return 0xDEAD0001'u64 or uint64(idx)

    if not serializeNewick(gWs):
      return 0xDEAD0002'u64 or uint64(idx)

    h = fnv64(h, uint64(gWs.numNodes))
    h = fnv64(h, uint64(gWs.newickLen))
    h = fnv64(h, uint64(int64(cophR * 1000000.0 + 0.5)))
    h = fnv64(h, uint64(int64(gWs.nodes[gWs.rootNode].height * 1000000.0 + 0.5)))

    for i in 0 ..< int(gWs.numNodes):
      let nd = gWs.nodes[i]
      h = fnv64(h, uint64(int64(nd.leftLen * 100000.0 + 0.5)))
      h = fnv64(h, uint64(int64(nd.rightLen * 100000.0 + 0.5)))

    for i in 0 ..< int(gWs.newickLen):
      h = fnv64(h, uint64(ord(gWs.newick[i])))

  result = h
