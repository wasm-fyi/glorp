{.push checks: off.}

import types
import wam
import programs

proc mixStats(hIn: uint64): uint64 =
  var h = hIn
  h = fnv1a64U64(h, gWam.solHash)
  h = fnv1a64U64(h, uint64(gWam.solCount))
  h = fnv1a64U64(h, gWam.stepCount)
  h = fnv1a64U64(h, gWam.unifyCount)
  h = fnv1a64U64(h, gWam.trailCount)
  h = fnv1a64U64(h, gWam.backtrackCount)
  h

proc benchmark*(): uint64 {.exportc.} =
  var acc = 14695981039346656037'u64

  if not runAppendAndNrevProgram():
    return 0xDEAD0001'u64
  acc = mixStats(acc)

  if not runDeepUnifyProgram():
    return 0xDEAD0002'u64
  acc = mixStats(acc)

  if not runNQueensProgram(4, 2'u32):
    return 0xDEAD0003'u64
  acc = mixStats(acc)

  if not runNQueensProgram(5, 10'u32):
    return 0xDEAD0004'u64
  acc = mixStats(acc)

  if not runNQueensProgram(6, 4'u32):
    return 0xDEAD0005'u64
  acc = mixStats(acc)

  if not runGraphColoringProgram():
    return 0xDEAD0006'u64
  acc = mixStats(acc)

  acc
