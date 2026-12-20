{.push checks: off.}

import gc
import workload

var gGc: MarkSweepGC

proc fnv1a64U64(h: uint64, v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = acc xor ((v shr (s * 8)) and 0xff'u64)
    acc *= 1099511628211'u64
  acc

proc benchmark*(): uint64 {.exportc.} =
  var checksum = 14695981039346656037'u64

  let h1 = runCyclePreservationTest(gGc)
  if h1 == 0'u64: return 0xDEAD0001'u64
  checksum = fnv1a64U64(checksum, h1)

  let h2 = runMultiClassChurn(gGc)
  if h2 == 0'u64: return 0xDEAD0002'u64
  checksum = fnv1a64U64(checksum, h2)

  checksum
