{.push checks: off.}
import rigid_world, scenes

var gWorld: RigidWorld

proc benchmark*(): uint64 {.exportc.} =
  var h = 14695981039346656037'u64

  # 1. Tall 14-box tower with 10x heavy top cap + self-check
  let (h1, ok1) = runTowerStack(gWorld, h)
  if not ok1:
    return 0xDEAD0001'u64
  h = h1

  # 2. Stepped pyramid impact
  h = runPyramidImpact(gWorld, h)

  # 3. Domino cascade into tower
  h = runDominoCascade(gWorld, h)

  h
