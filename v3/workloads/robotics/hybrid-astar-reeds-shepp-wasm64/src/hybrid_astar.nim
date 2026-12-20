{.push checks: off.}
{.compile: "rs_simd.c".}

import std/math
import reeds_shepp
import grid_map

proc rs_check_clearance_4*(
  dist_grid: ptr float32,
  grid_w, grid_h: cint,
  inv_res, veh_rad: float32,
  xs, ys, coss, sins: ptr float32,
  front_off, rear_off: float32
): cint {.importc.}

proc rs_eval_lengths_4*(
  xs, ys, phis, out_lens: ptr float32
) {.importc.}

const
  MAX_NODES = 16384
  VOXEL_COUNT = GRID_W * GRID_H * THETA_BINS
  R_MIN = 4.2'f32
  PRIM_STEP = 1.05'f32
  WHEELBASE = 2.6'f32

type
  SearchNode* = object
    x*, y*, th*: float32
    g*, h*, f*: float32
    parent*: int32
    dir*: int8    # +1 forward, -1 reverse
    steer*: int8  # -1, 0, +1
    voxel*: int32

  HeapItem = object
    nodeIdx: int32
    f: float32

  PlanResult* = object
    found*: bool
    pathLen*: float32
    expanded*: int32
    waypoints*: int32
    gearSwitches*: int32
    endX*, endY*, endTh*: float32

var
  gNodes: array[MAX_NODES, SearchNode]
  gHeap: array[MAX_NODES, HeapItem]
  gClosed: array[VOXEL_COUNT, uint8]
  gBestG: array[VOXEL_COUNT, float32]

proc poseToVoxel(x, y, th: float32): int32 {.inline.} =
  let ix = clamp(int(x * INV_RES), 0, GRID_W - 1)
  let iy = clamp(int(y * INV_RES), 0, GRID_H - 1)
  let it = clamp(int((mod2Pi(th) / TWO_PI_F) * float32(THETA_BINS)), 0, THETA_BINS - 1)
  return int32((iy * GRID_W + ix) * THETA_BINS + it)

proc isRsCollisionFree(lot: ParkingLot, sx, sy, sth: float32, path: RsPath): bool =
  let total = path.totalLen
  if total < 1e-4'f32: return true
  let steps = max(4, min(64, int(total / 0.45'f32) + 1))

  var xs: array[4, float32]
  var ys: array[4, float32]
  var cs: array[4, float32]
  var ss: array[4, float32]

  var i = 1
  while i <= steps:
    var batch = 0
    for b in 0 ..< 4:
      let sIdx = if i + b <= steps: i + b else: steps
      let d = total * (float32(sIdx) / float32(steps))
      let pose = evalRsPose(sx, sy, sth, R_MIN, path, d)
      xs[b] = pose.x
      ys[b] = pose.y
      cs[b] = cos(pose.th)
      ss[b] = sin(pose.th)
      batch += 1

    let mask = rs_check_clearance_4(
      unsafeAddr lot.dist[0], cint(GRID_W), cint(GRID_H),
      INV_RES, VEH_RAD,
      addr xs[0], addr ys[0], addr cs[0], addr ss[0],
      FRONT_OFF, REAR_OFF
    )
    if mask != 0xF:
      return false
    i += 4
  return true

proc planHybridAStar*(lot: var ParkingLot, sx, sy, sth, gx, gy, gth: float32): PlanResult =
  computeHolonomicHeuristic(lot, gx, gy)
  for i in 0 ..< VOXEL_COUNT:
    gClosed[i] = 0
    gBestG[i] = 1e9'f32

  var numNodes: int32 = 0
  var heapLen: int32 = 0

  template pushHeap(idx: int32, fVal: float32) =
    var cur = heapLen
    gHeap[cur] = HeapItem(nodeIdx: idx, f: fVal)
    heapLen += 1
    while cur > 0:
      let par = (cur - 1) shr 1
      if gHeap[par].f <= gHeap[cur].f: break
      let tmp = gHeap[par]
      gHeap[par] = gHeap[cur]
      gHeap[cur] = tmp
      cur = par

  let sv = poseToVoxel(sx, sy, sth)
  let dx0 = gx - sx
  let dy0 = gy - sy
  let h0 = max(lot.holonomicH[clamp(int(sy * INV_RES), 0, GRID_H - 1) * GRID_W + clamp(int(sx * INV_RES), 0, GRID_W - 1)],
               lookupRsHeuristic(dx0, dy0, gth - sth, R_MIN))

  gNodes[0] = SearchNode(
    x: sx, y: sy, th: wrapPi(sth),
    g: 0.0'f32, h: h0, f: h0,
    parent: -1, dir: 1, steer: 0, voxel: sv
  )
  gBestG[sv] = 0.0'f32
  numNodes = 1
  pushHeap(0, h0)

  let maxDelta = atanF(WHEELBASE / R_MIN)
  const dirs = [1'i8, 1'i8, 1'i8, -1'i8, -1'i8, -1'i8]
  const steers = [-1'i8, 0'i8, 1'i8, -1'i8, 0'i8, 1'i8]

  var expanded: int32 = 0
  var bestFallbackIdx: int32 = 0
  var bestFallbackDist: float32 = 1e9'f32

  while heapLen > 0 and expanded < 3600 and numNodes + 8 < MAX_NODES:
    let top = gHeap[0]
    heapLen -= 1
    if heapLen > 0:
      gHeap[0] = gHeap[heapLen]
      var cur = 0'i32
      while true:
        let l = (cur shl 1) + 1
        let r = l + 1
        var best = cur
        if l < heapLen and gHeap[l].f < gHeap[best].f: best = l
        if r < heapLen and gHeap[r].f < gHeap[best].f: best = r
        if best == cur: break
        let tmp = gHeap[cur]
        gHeap[cur] = gHeap[best]
        gHeap[best] = tmp
        cur = best

    let nid = top.nodeIdx
    let cur = gNodes[nid]
    if gClosed[cur.voxel] != 0:
      continue
    gClosed[cur.voxel] = 1
    expanded += 1

    let goalDx = gx - cur.x
    let goalDy = gy - cur.y
    let goalDist = sqrt(goalDx * goalDx + goalDy * goalDy)
    if goalDist < bestFallbackDist:
      bestFallbackDist = goalDist
      bestFallbackIdx = nid

    # Analytic Reeds-Shepp shot-to-goal expansion when near or every 6th expansion
    if goalDist < 12.0'f32 or (expanded and 7) == 0:
      # Rotate goal delta into node frame
      let c = cos(-cur.th)
      let s = sin(-cur.th)
      let localDx = goalDx * c - goalDy * s
      let localDy = goalDx * s + goalDy * c
      let rs = solveReedsShepp(localDx, localDy, gth - cur.th, R_MIN)
      if rs.totalLen < 28.0'f32 and isRsCollisionFree(lot, cur.x, cur.y, cur.th, rs):
        var switches: int32 = 0
        var prevDir = cur.dir
        var pIdx = nid
        var wp: int32 = 1
        while pIdx >= 0:
          let pn = gNodes[pIdx]
          if pn.parent >= 0 and pn.dir != prevDir:
            switches += 1
          prevDir = pn.dir
          pIdx = pn.parent
          wp += 1
        return PlanResult(
          found: true,
          pathLen: cur.g + rs.totalLen,
          expanded: expanded,
          waypoints: wp + rs.count,
          gearSwitches: switches,
          endX: gx,
          endY: gy,
          endTh: gth
        )

    # Expand 6 bicycle primitives; batch first 4 through SIMD128 collision check
    var candX: array[8, float32]
    var candY: array[8, float32]
    var candTh: array[8, float32]
    var candCos: array[8, float32]
    var candSin: array[8, float32]

    for m in 0 ..< 6:
      let d = float32(dirs[m]) * PRIM_STEP
      let delta = float32(steers[m]) * maxDelta
      var nx, ny, nth: float32
      if steers[m] == 0:
        nx = cur.x + d * cos(cur.th)
        ny = cur.y + d * sin(cur.th)
        nth = cur.th
      else:
        let beta = (d / WHEELBASE) * tanF(delta)
        let rTurn = d / beta
        nth = wrapPi(cur.th + beta)
        nx = cur.x + rTurn * (sin(nth) - sin(cur.th))
        ny = cur.y + rTurn * (-cos(nth) + cos(cur.th))
      candX[m] = nx
      candY[m] = ny
      candTh[m] = nth
      candCos[m] = cos(nth)
      candSin[m] = sin(nth)

    for b in 6 ..< 8:
      candX[b] = candX[5]
      candY[b] = candY[5]
      candTh[b] = candTh[5]
      candCos[b] = candCos[5]
      candSin[b] = candSin[5]

    let mask0 = rs_check_clearance_4(
      unsafeAddr lot.dist[0], cint(GRID_W), cint(GRID_H),
      INV_RES, VEH_RAD,
      addr candX[0], addr candY[0], addr candCos[0], addr candSin[0],
      FRONT_OFF, REAR_OFF
    )
    let mask1 = rs_check_clearance_4(
      unsafeAddr lot.dist[0], cint(GRID_W), cint(GRID_H),
      INV_RES, VEH_RAD,
      addr candX[4], addr candY[4], addr candCos[4], addr candSin[4],
      FRONT_OFF, REAR_OFF
    )
    let fullMask = int(mask0) or (int(mask1) shl 4)

    var heurXs: array[4, float32]
    var heurYs: array[4, float32]
    var heurPs: array[4, float32]
    var heurOut: array[4, float32]
    for k in 0 ..< 4:
      heurXs[k] = gx - candX[k]
      heurYs[k] = gy - candY[k]
      heurPs[k] = wrapPi(gth - candTh[k])
    rs_eval_lengths_4(addr heurXs[0], addr heurYs[0], addr heurPs[0], addr heurOut[0])

    for m in 0 ..< 6:
      if (fullMask and (1 shl m)) == 0:
        continue
      let nv = poseToVoxel(candX[m], candY[m], candTh[m])
      if gClosed[nv] != 0:
        continue

      var stepCost = PRIM_STEP
      if dirs[m] < 0: stepCost *= 1.55'f32
      if dirs[m] != cur.dir: stepCost += 2.2'f32
      if steers[m] != cur.steer: stepCost += 0.18'f32
      let ng = cur.g + stepCost

      if ng < gBestG[nv]:
        gBestG[nv] = ng
        let gxIdx = clamp(int(candY[m] * INV_RES), 0, GRID_H - 1) * GRID_W + clamp(int(candX[m] * INV_RES), 0, GRID_W - 1)
        let h2d = lot.holonomicH[gxIdx]
        let hrs = lookupRsHeuristic(gx - candX[m], gy - candY[m], gth - candTh[m], R_MIN)
        let hEst = if m < 4: max(h2d, max(hrs, heurOut[m])) else: max(h2d, hrs)
        let nf = ng + hEst * 1.05'f32

        let childIdx = numNodes
        numNodes += 1
        gNodes[childIdx] = SearchNode(
          x: candX[m], y: candY[m], th: candTh[m],
          g: ng, h: hEst, f: nf,
          parent: nid, dir: dirs[m], steer: steers[m], voxel: nv
        )
        pushHeap(childIdx, nf)

  let fb = gNodes[bestFallbackIdx]
  return PlanResult(
    found: false,
    pathLen: fb.g,
    expanded: expanded,
    waypoints: 1,
    gearSwitches: 0,
    endX: fb.x,
    endY: fb.y,
    endTh: fb.th
  )
