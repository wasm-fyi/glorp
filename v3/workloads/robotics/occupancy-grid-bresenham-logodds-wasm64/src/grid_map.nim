{.push checks: off.}

proc c_sin(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc c_cos(x: float64): float64 {.importc: "cos", header: "<math.h>".}
proc c_sqrt(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc c_floor(x: float64): float64 {.importc: "floor", header: "<math.h>".}
proc c_fabs(x: float64): float64 {.importc: "fabs", header: "<math.h>".}

template sin64*(x: float64): float64 = c_sin(x)
template cos64*(x: float64): float64 = c_cos(x)
template sqrt64*(x: float64): float64 = c_sqrt(x)
template floor64*(x: float64): float64 = c_floor(x)
template fabs64*(x: float64): float64 = c_fabs(x)

const
  PI* = 3.14159265358979323846'f64
  GRID_W* = 256
  GRID_H* = 256
  GRID_CELLS* = GRID_W * GRID_H
  CELL_RES_M* = 0.08'f64      # 8 cm/cell -> 20.48 m x 20.48 m
  INV_RES* = 1.0'f64 / CELL_RES_M

  LO_MIN*: int8 = -100'i8
  LO_MAX*: int8 = 100'i8
  LO_FREE*: int8 = -4'i8      # log(p_free / (1 - p_free)) scaled
  LO_OCC*: int8 = 14'i8       # log(p_occ / (1 - p_occ)) scaled
  LO_OCC_THRESH*: int8 = 24'i8
  LO_FREE_THRESH*: int8 = -16'i8

type
  OccupancyGrid* = object
    cells*: array[GRID_CELLS, int8]
    hitCounts*: array[GRID_CELLS, uint8]
    raysCast*: uint32
    cellsUpdated*: uint32

  MapStats* = object
    occupied*: uint32
    free*: uint32
    unknown*: uint32
    frontiers*: uint32
    despeckledOcc*: uint32
    sumLogOdds*: int64

proc initGrid*(g: var OccupancyGrid) =
  for i in 0 ..< GRID_CELLS:
    g.cells[i] = 0'i8
    g.hitCounts[i] = 0'u8
  g.raysCast = 0'u32
  g.cellsUpdated = 0'u32

proc worldToGrid*(wx, wy: float64; gx, gy: var int32) {.inline.} =
  gx = int32(floor64(wx * INV_RES))
  gy = int32(floor64(wy * INV_RES))

proc clampLogOdds(cur, delta: int8): int8 {.inline.} =
  let v = int32(cur) + int32(delta)
  if v > int32(LO_MAX): LO_MAX
  elif v < int32(LO_MIN): LO_MIN
  else: int8(v)

proc updateCell(g: var OccupancyGrid; x, y: int32; delta: int8; isHit: bool) {.inline.} =
  if x < 0 or x >= int32(GRID_W) or y < 0 or y >= int32(GRID_H):
    return
  let idx = int(y) * GRID_W + int(x)
  g.cells[idx] = clampLogOdds(g.cells[idx], delta)
  if isHit and g.hitCounts[idx] < 255'u8:
    g.hitCounts[idx] = g.hitCounts[idx] + 1'u8
  g.cellsUpdated += 1'u32

proc castRayBresenham*(g: var OccupancyGrid; x0In, y0In, x1In, y1In: int32; hasHit: bool) =
  ## Integer Bresenham DDA from sensor cell (x0, y0) to beam endpoint (x1, y1).
  ## Marks traversed cells free (LO_FREE) and endpoint occupied (LO_OCC) if hasHit.
  var x = x0In
  var y = y0In
  let dx = if x1In >= x0In: x1In - x0In else: x0In - x1In
  let dy = if y1In >= y0In: y1In - y0In else: y0In - y1In
  let sx: int32 = if x0In < x1In: 1 else: -1
  let sy: int32 = if y0In < y1In: 1 else: -1

  var err = dx - dy
  g.raysCast += 1'u32

  var steps = 0
  let maxSteps = GRID_W + GRID_H + 4
  while steps < maxSteps:
    if x == x1In and y == y1In:
      if hasHit:
        g.updateCell(x, y, LO_OCC, true)
      else:
        g.updateCell(x, y, LO_FREE, false)
      break
    g.updateCell(x, y, LO_FREE, false)
    let e2 = err shl 1
    if e2 > -dy:
      err -= dy
      x += sx
    if e2 < dx:
      err += dx
      y += sy
    steps += 1

proc integrateScan*(
  g: var OccupancyGrid;
  rx, ry, rTheta: float64;
  ranges: openArray[float64];
  angleMin, angleInc, maxRange: float64
) =
  var gx0, gy0: int32
  worldToGrid(rx, ry, gx0, gy0)
  let n = ranges.len
  for i in 0 ..< n:
    let rawR = ranges[i]
    var r = rawR
    var isHit = true
    if r <= 0.05 or r >= maxRange:
      r = maxRange
      isHit = false
    let beamAngle = rTheta + angleMin + float64(i) * angleInc
    let ex = rx + r * cos64(beamAngle)
    let ey = ry + r * sin64(beamAngle)
    var gx1, gy1: int32
    worldToGrid(ex, ey, gx1, gy1)
    g.castRayBresenham(gx0, gy0, gx1, gy1, isHit)

proc computeMapStats*(g: OccupancyGrid): MapStats =
  var st: MapStats
  for y in 0 ..< GRID_H:
    let rowBase = y * GRID_W
    for x in 0 ..< GRID_W:
      let lo = g.cells[rowBase + x]
      st.sumLogOdds += int64(lo)
      if lo >= LO_OCC_THRESH:
        st.occupied += 1'u32
        # Check 8-neighborhood support to count non-isolated occupied cells
        var neighbors = 0
        if x > 0 and x + 1 < GRID_W and y > 0 and y + 1 < GRID_H:
          for oy in -1 .. 1:
            let nBase = (y + oy) * GRID_W
            for ox in -1 .. 1:
              if ox == 0 and oy == 0: continue
              if g.cells[nBase + x + ox] >= LO_OCC_THRESH:
                neighbors += 1
        if neighbors >= 1:
          st.despeckledOcc += 1'u32
      elif lo <= LO_FREE_THRESH:
        st.free += 1'u32
        # Frontier: free cell adjacent (4-connected) to an unknown cell
        var isFrontier = false
        if x > 0 and g.cells[rowBase + x - 1] > LO_FREE_THRESH and g.cells[rowBase + x - 1] < LO_OCC_THRESH:
          isFrontier = true
        elif x + 1 < GRID_W and g.cells[rowBase + x + 1] > LO_FREE_THRESH and g.cells[rowBase + x + 1] < LO_OCC_THRESH:
          isFrontier = true
        elif y > 0 and g.cells[(y - 1) * GRID_W + x] > LO_FREE_THRESH and g.cells[(y - 1) * GRID_W + x] < LO_OCC_THRESH:
          isFrontier = true
        elif y + 1 < GRID_H and g.cells[(y + 1) * GRID_W + x] > LO_FREE_THRESH and g.cells[(y + 1) * GRID_W + x] < LO_OCC_THRESH:
          isFrontier = true
        if isFrontier:
          st.frontiers += 1'u32
      else:
        st.unknown += 1'u32
  st
