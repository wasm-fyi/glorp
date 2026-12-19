{.push checks: off.}

const
  MAX_TAXA* = 48
  MAX_NODES* = MAX_TAXA * 2
  MAX_EDGES* = MAX_TAXA * 2
  MSA_LEN* = 512
  NEWICK_CAP* = 4096

type
  DistModel* = enum
    dmJukesCantor
    dmKimura2P

  AdjEdge* = object
    to*: int32
    length*: float64

  PhyloNode* = object
    neighbors*: array[4, AdjEdge]
    degree*: int32
    taxonId*: int32 # >= 0 for leaf, -1 for internal

  PhyloTree* = object
    nodes*: array[MAX_NODES, PhyloNode]
    numNodes*: int32
    numLeaves*: int32
    totalLength*: float64

  DistMatrix* = object
    n*: int32
    data*: array[MAX_TAXA * MAX_TAXA, float64]

proc c_log*(x: float64): float64 {.importc: "log", header: "<math.h>".}
proc c_sqrt*(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc glorp_heap_reset*() {.importc: "glorp_heap_reset", header: "glorp_shim.h".}

proc idx*(n, i, j: int32): int32 {.inline.} =
  i * n + j

proc splitmix64*(st: var uint64): uint64 {.inline.} =
  st += 0x9E3779B97F4A7C15'u64
  var z = st
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc randUnit*(st: var uint64): float64 {.inline.} =
  let r = splitmix64(st) shr 11
  float64(r) * (1.0 / 9007199254740992.0)

{.pop.}
