{.push checks: off.}

type
  SensorGraph* = object
    n*: int32
    maxDeg*: int32
    adj*: seq[seq[int32]]

proc splitmix64*(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  result = z xor (z shr 31)

proc fnvMix*(h: uint64, v: uint64): uint64 {.inline.} =
  result = (h xor v) * 1099511628211'u64

proc hasEdge(g: SensorGraph, u, v: int32): bool =
  for x in g.adj[u]:
    if x == v:
      return true
  false

proc addEdge(g: var SensorGraph, u, v: int32) =
  if u == v or hasEdge(g, u, v):
    return
  g.adj[u].add(v)
  g.adj[v].add(u)

proc buildSensorNetwork*(n: int32, clusterCount: int32, seed: uint64): SensorGraph =
  var st = seed
  result.n = n
  result.adj = newSeq[seq[int32]](n)

  # Build sparse geometric-clustered sensor mesh with degree-1 leaves and twin relays
  let coreN = (n * 3) div 4
  for u in 0'i32 ..< coreN:
    let deg = 2'i32 + int32(splitmix64(st) mod 4'u64)
    for k in 0'i32 ..< deg:
      let r = splitmix64(st)
      let span = 1'i32 + int32(r mod 18'u64)
      let v = (u + span) mod coreN
      addEdge(result, u, v)
    # Cross-cluster long link
    if (splitmix64(st) and 7'u64) == 0'u64:
      let target = int32(splitmix64(st) mod uint64(coreN))
      addEdge(result, u, target)

  # Attach degree-1 sensor leaves and twin-neighborhood pairs to exercise kernelizer
  var u = coreN
  while u < n:
    let hub = int32(splitmix64(st) mod uint64(coreN))
    addEdge(result, u, hub)
    if (u + 1 < n) and ((splitmix64(st) and 1'u64) == 0'u64):
      # Twin relay vertex sharing identical neighborhood with u
      for nb in result.adj[u]:
        addEdge(result, u + 1, nb)
      u += 2
    else:
      u += 1

  var md = 0'i32
  for i in 0'i32 ..< n:
    let d = int32(result.adj[i].len)
    if d > md:
      md = d
  result.maxDeg = md
