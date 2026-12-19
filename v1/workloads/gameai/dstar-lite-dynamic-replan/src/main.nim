{.push checks: off.}

import types, world, dstar

proc glorp_heap_reset() {.importc: "glorp_heap_reset".}

proc mix64(hIn, x: uint64): uint64 {.inline.} =
  var h = hIn xor x
  h *= 0x100000001b3'u64
  h = h xor (h shr 33)
  h *= 0xff51afd7ed558ccd'u64
  h = h xor (h shr 33)
  result = h

proc verifyOptimality(): bool =
  ## Verify D* Lite path cost matches full ground-truth Dijkstra after mid-run dynamic barricade.
  var grid = generateScenario(24, 24, 0)
  var planner = initDStarLite(grid, 2, 2, 21, 21)
  planner.computeShortestPath(grid)

  var lastStart = planner.startCell
  # Inject dynamic wall directly in front of the planned corridor
  for y in 4'i32 .. 12'i32:
    grid.truth[y * grid.w + 8] = INF_COST
  discard planner.scanAndReplan(grid, lastStart, 12)

  let refCost = referenceShortestPathCost(grid, 2, 2, 21, 21)
  if planner.g[planner.startCell] != refCost:
    return false
  if refCost >= INF_COST:
    return false
  return true

proc runNavigationEpisode(scenarioId: int32; hIn: uint64): uint64 =
  var grid = generateScenario(64, 64, scenarioId)
  var planner = initDStarLite(grid, 2, 2, 61, 61)
  planner.computeShortestPath(grid)

  var h = hIn
  var lastStart = planner.startCell
  var steps = 0

  # Initial sensor scan at start
  discard planner.scanAndReplan(grid, lastStart, 6)

  while planner.startCell != planner.goalCell and steps < 800:
    # Mid-episode dynamic obstacle wave (simulating moving gate / collapsed ceiling)
    if steps == 35:
      for k in -2'i32 .. 2'i32:
        let bx = 28'i32 + k
        let by = 32'i32
        if grid.inBounds(bx, by):
          grid.truth[by * grid.w + bx] = INF_COST
    elif steps == 70:
      for k in -3'i32 .. 3'i32:
        let bx = 42'i32
        let by = 24'i32 + k
        if grid.inBounds(bx, by):
          grid.truth[by * grid.w + bx] = INF_COST

    discard planner.scanAndReplan(grid, lastStart, 6)

    let nextC = planner.bestNextCell(grid)
    if nextC < 0 or planner.g[planner.startCell] >= INF_COST:
      break
    planner.startCell = nextC
    inc(steps)

    h = mix64(h, uint64(planner.startCell))
    h = mix64(h, uint64(planner.g[planner.startCell]))

  # Cross-check final D* Lite cost from current position (0 if goal reached) against Dijkstra
  let sx = planner.startCell mod grid.w
  let sy = planner.startCell div grid.w
  let refCost = referenceShortestPathCost(grid, sx, sy, 61, 61)
  if planner.g[planner.startCell] != refCost:
    return 0xDEAD0002'u64

  h = mix64(h, uint64(steps))
  h = mix64(h, planner.expansions)
  h = mix64(h, planner.replans)
  h = mix64(h, uint64(planner.km))
  result = h

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  if not verifyOptimality():
    return 0xDEAD0001'u64

  var h = 0xcbf29ce484222325'u64
  h = runNavigationEpisode(0, h)
  h = runNavigationEpisode(1, h)
  result = h
