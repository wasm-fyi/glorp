{.push checks: off.}
import lattice, rk4_solver, scenes

var gWorld: SoftLattice
var gScratch: Rk4Scratch

proc benchmark*(): uint64 {.exportc.} =
  var h = 0x524B34534F465432'u64 # "RK4SOFT2"

  h = runSceneSoftCube(gWorld, gScratch, h)
  if (h and 0xFFFF0000'u64) == 0xDEAD0000'u64:
    return h

  h = runSceneCushionIndent(gWorld, gScratch, h)
  if (h and 0xFFFF0000'u64) == 0xDEAD0000'u64:
    return h

  h = runSceneCantilever(gWorld, gScratch, h)
  return h
