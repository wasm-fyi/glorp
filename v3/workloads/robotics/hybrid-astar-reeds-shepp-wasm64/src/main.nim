{.push checks: off.}

import reeds_shepp
import grid_map
import hybrid_astar

var gLot: ParkingLot

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  return (h xor v) * 1099511628211'u64

proc quantF32(h: uint64, x, scale: float32): uint64 {.inline.} =
  var s = x * scale
  if s > 2147483000.0'f32: s = 2147483000.0'f32
  if s < -2147483000.0'f32: s = -2147483000.0'f32
  let q = int32(s)
  return fnv1a64(h, uint64(cast[uint32](q)))

proc benchmark*(): uint64 {.exportc.} =
  buildParkingLot(gLot)
  buildRsLut(4.2'f32)

  # Four autonomous parking maneuvers through the cluttered lot
  const starts = [
    (5.5'f32, 18.0'f32, 0.0'f32),
    (31.0'f32, 19.0'f32, 3.14159265'f32),
    (8.0'f32, 39.0'f32, 0.15'f32),
    (29.0'f32, 39.5'f32, -2.9'f32)
  ]
  const goals = [
    (23.2'f32, 3.6'f32, 1.5707963'f32),   # Perpendicular reverse-in bay
    (16.0'f32, 24.8'f32, 0.0'f32),        # Parallel bay top aisle
    (32.5'f32, 19.0'f32, 1.5707963'f32),  # Cross-lot tight chicane
    (16.0'f32, 24.8'f32, 3.14159265'f32)  # Reverse parallel park
  ]

  var hash = 14695981039346656037'u64
  for s in 0 ..< 4:
    let st = starts[s]
    let gl = goals[s]
    let res = planHybridAStar(gLot, st[0], st[1], st[2], gl[0], gl[1], gl[2])
    hash = fnv1a64(hash, if res.found: 1'u64 else: 0'u64)
    hash = quantF32(hash, res.pathLen, 1000.0'f32)
    hash = fnv1a64(hash, uint64(res.expanded))
    hash = fnv1a64(hash, uint64(res.waypoints))
    hash = fnv1a64(hash, uint64(res.gearSwitches))
    hash = quantF32(hash, res.endX, 1000.0'f32)
    hash = quantF32(hash, res.endY, 1000.0'f32)
    hash = quantF32(hash, res.endTh, 1000.0'f32)

  return hash
