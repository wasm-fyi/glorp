import panicoverride
import vm

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc xxh64(input: pointer, len: csize_t, seed: uint64): uint64 {.importc: "XXH64", cdecl.}

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorpHeapReset()
  var acc: uint64 = 0x517cc1b727220a95'u64
  var round: int32 = 0
  while round < 20:
    var p: int32 = 0
    while p < 4:
      let res = runProgram(p, round * 37 + p * 13 + 5)
      var buf: array[2, uint64]
      buf[0] = res
      buf[1] = uint64(round * 19 + p)
      acc = xxh64(addr buf[0], csize_t(sizeof(buf)), acc)
      p += 1
    round += 1
  result = acc
