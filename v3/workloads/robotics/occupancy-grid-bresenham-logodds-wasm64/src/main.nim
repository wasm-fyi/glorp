{.push checks: off.}

import grid_map
import lidar_sim

var
  gGrid: OccupancyGrid
  gRanges: array[NUM_BEAMS, float64]

proc fnv1a64(hIn, x: uint64): uint64 {.inline.} =
  var h = hIn xor x
  h *= 0x100000001b3'u64
  h = h xor (h shr 33)
  h *= 0xff51afd7ed558ccd'u64
  h xor (h shr 33)

proc verifyBresenhamAndLogOdds(): bool =
  initGrid(gGrid)

  # 1. Diagonal + steep rays across octants must terminate accurately
  gGrid.castRayBresenham(20, 20, 32, 25, true)
  gGrid.castRayBresenham(20, 20, 8, 15, true)
  gGrid.castRayBresenham(20, 20, 23, 35, true)
  gGrid.castRayBresenham(20, 20, 17, 5, false)

  if gGrid.cells[25 * GRID_W + 32] != LO_OCC: return false
  if gGrid.cells[15 * GRID_W + 8] != LO_OCC: return false
  if gGrid.cells[35 * GRID_W + 23] != LO_OCC: return false
  if gGrid.cells[5 * GRID_W + 17] != LO_FREE: return false
  # Origin cell (20, 20) traversed 4 times -> 4 * (-4) = -16
  if gGrid.cells[20 * GRID_W + 20] != -16'i8: return false

  # 2. Clamping check: repeated hits must clamp at LO_MAX (100), repeated misses at LO_MIN (-100)
  for _ in 0 ..< 40:
    gGrid.castRayBresenham(10, 10, 40, 10, true)
  if gGrid.cells[10 * GRID_W + 40] != LO_MAX: return false
  if gGrid.cells[10 * GRID_W + 25] != LO_MIN: return false
  true

proc benchmark*(): uint64 {.exportc.} =
  if not verifyBresenhamAndLogOdds():
    return 0xDEAD000100000001'u64

  initGrid(gGrid)
  var rng = 0x517CC1B727220A95'u64

  for pIdx in 0 ..< NUM_POSES:
    let pose = generatePose(pIdx)
    simulateLidarScan(pose, rng, gRanges)
    gGrid.integrateScan(
      pose.x, pose.y, pose.theta,
      gRanges,
      LIDAR_ANGLE_MIN, LIDAR_ANGLE_INC, LIDAR_MAX_RANGE
    )

  let st = computeMapStats(gGrid)
  if st.occupied < 200'u32 or st.free < 5000'u32:
    return 0xDEAD000100000002'u64

  var h = 0xcbf29ce484222325'u64
  h = fnv1a64(h, uint64(gGrid.raysCast))
  h = fnv1a64(h, uint64(gGrid.cellsUpdated))
  h = fnv1a64(h, uint64(st.occupied))
  h = fnv1a64(h, uint64(st.free))
  h = fnv1a64(h, uint64(st.unknown))
  h = fnv1a64(h, uint64(st.frontiers))
  h = fnv1a64(h, uint64(st.despeckledOcc))
  h = fnv1a64(h, cast[uint64](st.sumLogOdds))

  # Pack 8 cells per uint64 across the full 256x256 grid
  var i = 0
  while i < GRID_CELLS:
    var word = 0'u64
    for k in 0 ..< 8:
      let b = cast[uint8](gGrid.cells[i + k])
      word = word or (uint64(b) shl (k * 8))
    h = fnv1a64(h, word)
    i += 8

  h
