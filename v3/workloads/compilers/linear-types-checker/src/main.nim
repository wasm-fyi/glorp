import panicoverride
import session_ir
import checker

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc xxh64(input: pointer, len: csize_t, seed: uint64): uint64 {.importc: "XXH64", cdecl.}

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorpHeapReset()
  var acc: uint64 = 0x517cc1b727220a95'u64
  var round: int32 = 0
  while round < 40:
    var v: int32 = 0
    while v < 8:
      var prog = buildProgram(v)
      var res = checkProgram(prog)
      var buf: array[2, uint64]
      buf[0] = res
      buf[1] = uint64(round * 37 + v)
      acc = xxh64(addr buf[0], csize_t(sizeof(buf)), acc)
      v += 1
    round += 1
  result = acc
