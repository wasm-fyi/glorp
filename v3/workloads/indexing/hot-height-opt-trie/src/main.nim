import panicoverride
import hot_workload

proc benchmark*(): uint64 {.exportc, cdecl.} =
  runHotWorkload()
