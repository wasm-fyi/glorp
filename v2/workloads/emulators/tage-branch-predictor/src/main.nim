import tage_tables
import trace_gen

proc glorp_heap_reset() {.importc, cdecl.}

proc runOnce(): uint64 =
  var pred = newTagePredictor()
  var acc = runTraceSuite(pred, 0xCAFEBABE'u32)
  acc = acc xor (runTraceSuite(pred, 0x12345678'u32) * 0x9E3779B97F4A7C15'u64)
  result = acc

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorp_heap_reset()
  result = runOnce()
