import panicoverride
import eventloop

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc xxh64(input: pointer, len: csize_t, seed: uint64): uint64 {.importc: "XXH64", cdecl.}

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorpHeapReset()
  var acc: uint64 = 0x9e3779b97f4a7c15'u64
  var round: int32 = 0
  while round < 20:
    var s: int32 = 0
    while s < 4:
      let res = runScenario(s, uint32(round * 131 + s * 17 + 7))
      var buf: array[2, uint64]
      buf[0] = res
      buf[1] = uint64(round * 41 + s)
      acc = xxh64(addr buf[0], csize_t(sizeof(buf)), acc)
      s += 1
    round += 1
  result = acc
