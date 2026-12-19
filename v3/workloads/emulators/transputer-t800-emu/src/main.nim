import t800_types, t800_isa, t800_prog

var gCluster: T800Cluster

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorp_heap_reset()
  initCluster(gCluster)
  loadTransputerPrograms(gCluster)

  var steps = 0
  let maxSteps = 50000
  while steps < maxSteps:
    var anyActive = false
    for n in 0 ..< NUM_NODES:
      if stepNode(gCluster, int32(n)):
        anyActive = true
    if not anyActive:
      break
    steps += 1

  # Verify all 4 T800 nodes halted cleanly & exercised CSP links, ALT, preemption, move2d, FPU
  for n in 0 ..< NUM_NODES:
    if not gCluster.nodes[n].halted:
      return 0xDEAD0800'u64 + uint64(n)

  if gCluster.statRendezvous == 0 or
     gCluster.statExtLinks == 0 or
     gCluster.statAltSelects == 0 or
     gCluster.statPreemptions == 0 or
     gCluster.statMove2d == 0 or
     gCluster.statFpuOps == 0:
    return 0xDEAD0899'u64

  var h = 0x543830305452414E'u64
  for n in 0 ..< NUM_NODES:
    h = XXH64(addr gCluster.nodes[n].mem[0], csize_t(MEM_SIZE), h)

  var stats: array[8, uint64]
  stats[0] = gCluster.statInstrs
  stats[1] = gCluster.statRendezvous
  stats[2] = gCluster.statExtLinks
  stats[3] = gCluster.statAltSelects
  stats[4] = gCluster.statPreemptions
  stats[5] = gCluster.statMove2d
  stats[6] = gCluster.statFpuOps
  stats[7] = uint64(steps)
  h = XXH64(addr stats[0], csize_t(sizeof(stats)), h)
  return h
