{.push checks: off.}

import graph
import domset

proc glorpHeapReset() {.importc: "glorp_heap_reset".}

proc runSuite(): uint64 =
  let configs = [
    (128'i32, 8'i32, 0x13579bdf2468ace0'u64),
    (192'i32, 12'i32, 0x2468ace013579bdf'u64),
    (256'i32, 16'i32, 0x369cf02468ace135'u64),
    (384'i32, 20'i32, 0x48c0148c259d36ae'u64),
    (512'i32, 24'i32, 0x5ae13579bdf24680'u64)
  ]

  var acc = 14695981039346656037'u64
  for cfg in configs:
    let g = buildSensorNetwork(cfg[0], cfg[1], cfg[2])
    let r = solveDominatingSet(g)
    if not r.valid:
      return 0xDEAD0001'u64
    acc = fnvMix(acc, uint64(r.domSize))
    acc = fnvMix(acc, uint64(r.kernelForced))
    acc = fnvMix(acc, uint64(r.twinPruned))
    acc = fnvMix(acc, uint64(r.redundantRemoved))
    acc = fnvMix(acc, r.dualLowerScaled)
    acc = fnvMix(acc, r.digest)
  acc

proc benchmark*(): uint64 {.exportc: "benchmark".} =
  glorpHeapReset()
  runSuite()
