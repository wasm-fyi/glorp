{.push checks: off.}

import suite

proc glorp_heap_reset() {.importc.}

proc runOnce(): uint64 =
  var h = 14695981039346656037'u64
  if not runIdrsSuite(h):
    return 0xDEAD4001'u64
  h

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  result = runOnce()
