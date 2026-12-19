import types
import grid_pyramid

proc csm_rotate_scan_simd*(
  lx, ly: ptr float32;
  n: int32;
  cos_t, sin_t, inv_res: float32;
  out_dx, out_dy: ptr int32
) {.importc, cdecl.}

proc csm_score_candidate_simd*(
  grid: ptr uint8;
  grid_dim, shift, tx, ty: int32;
  dx_cells, dy_cells: ptr int32;
  n: int32
): int32 {.importc, cdecl.}

proc getLevelPtr(pyr: var GridPyramid; level: int32): tuple[p: ptr uint8, dim: int32] {.inline.} =
  case level
  of 0: result = (addr pyr.l0[0], 256'i32)
  of 1: result = (addr pyr.l1[0], 128'i32)
  of 2: result = (addr pyr.l2[0], 64'i32)
  of 3: result = (addr pyr.l3[0], 32'i32)
  else: result = (addr pyr.l4[0], 16'i32)

proc heapPush(ws: var CsmWorkspace; node: BnbNode) {.inline.} =
  if ws.heapLen >= MaxHeapNodes: return
  var idx = ws.heapLen
  inc ws.heapLen
  while idx > 0:
    let parent = (idx - 1) shr 1
    if ws.heap[parent].score >= node.score:
      break
    ws.heap[idx] = ws.heap[parent]
    idx = parent
  ws.heap[idx] = node

proc heapPop(ws: var CsmWorkspace): BnbNode {.inline.} =
  result = ws.heap[0]
  dec ws.heapLen
  if ws.heapLen > 0:
    let last = ws.heap[ws.heapLen]
    var idx = 0'i32
    while true:
      let left = (idx shl 1) + 1
      if left >= ws.heapLen: break
      let right = left + 1
      var best = left
      if right < ws.heapLen and ws.heap[right].score > ws.heap[left].score:
        best = right
      if last.score >= ws.heap[best].score:
        break
      ws.heap[idx] = ws.heap[best]
      idx = best
    ws.heap[idx] = last

proc precomputeRotatedScans*(
  ws: var CsmWorkspace;
  centerTheta: float32;
  halfAngularWindow: float32;
  numAngles: int32
) =
  let stepTheta = (2.0'f32 * halfAngularWindow) / float32(numAngles - 1)
  for k in 0'i32 ..< numAngles:
    let th = centerTheta - halfAngularWindow + float32(k) * stepTheta
    ws.angles[k] = th
    let c = float32(glorpCos(float64(th)))
    let s = float32(glorpSin(float64(th)))
    let off = k * MaxScanPts
    csm_rotate_scan_simd(
      addr ws.scan.lx[0], addr ws.scan.ly[0], ws.scan.count,
      c, s, InvMapRes,
      addr ws.rotDx[off], addr ws.rotDy[off]
    )

proc scoreAtLevel*(ws: var CsmWorkspace; level, thetaIdx, tx, ty: int32): int32 {.inline.} =
  let (gPtr, gDim) = getLevelPtr(ws.pyr, level)
  let off = thetaIdx * MaxScanPts
  result = csm_score_candidate_simd(
    gPtr, gDim, level, tx, ty,
    addr ws.rotDx[off], addr ws.rotDy[off],
    ws.scan.count
  )

# Olson / Cartographer Branch-and-Bound global 2D correlative scan matcher.
proc branchAndBoundMatch*(
  ws: var CsmWorkspace;
  initXCell, initYCell: int32;
  initTheta: float32;
  transRadiusCells: int32;
  halfAngleRad: float32;
  numAngles: int32
): Pose2D =
  precomputeRotatedScans(ws, initTheta, halfAngleRad, numAngles)

  ws.heapLen = 0
  let rootStep = 16'i32 # Level 4 cell size = 2^4 = 16 cells
  let minX = max(0'i32, ((initXCell - transRadiusCells) and not 15'i32))
  let maxX = min(MapDim - rootStep, ((initXCell + transRadiusCells) and not 15'i32))
  let minY = max(0'i32, ((initYCell - transRadiusCells) and not 15'i32))
  let maxY = min(MapDim - rootStep, ((initYCell + transRadiusCells) and not 15'i32))

  var bestScore = -1'i32
  var bestX = initXCell
  var bestY = initYCell
  var bestThetaIdx = 0'i32

  # Seed an initial baseline score at the center hypothesis to tighten early pruning
  let midTheta = numAngles shr 1
  bestScore = scoreAtLevel(ws, 0, midTheta, initXCell, initYCell)
  bestX = initXCell
  bestY = initYCell
  bestThetaIdx = midTheta

  # Push all Level-4 coarse root nodes onto max-heap
  for a in 0'i32 ..< numAngles:
    var ry = minY
    while ry <= maxY:
      var rx = minX
      while rx <= maxX:
        let s = scoreAtLevel(ws, 4, a, rx, ry)
        if s > bestScore:
          heapPush(ws, BnbNode(
            score: s,
            level: 4'i16,
            thetaIdx: int16(a),
            cx: int16(rx),
            cy: int16(ry)
          ))
        rx += rootStep
      ry += rootStep

  var nodesPopped = 0'u32
  var leafEval = 1'u32

  while ws.heapLen > 0:
    let node = heapPop(ws)
    inc nodesPopped
    if node.score <= bestScore:
      # Remaining nodes in max-heap have upper bound <= bestScore -> globally optimal!
      break

    if node.level == 0:
      if node.score > bestScore:
        bestScore = node.score
        bestX = int32(node.cx)
        bestY = int32(node.cy)
        bestThetaIdx = int32(node.thetaIdx)
    else:
      let childLevel = int32(node.level) - 1
      let step = 1'i32 shl childLevel
      let nx0 = int32(node.cx)
      let ny0 = int32(node.cy)
      let a = int32(node.thetaIdx)

      for dy in 0'i32 .. 1'i32:
        let cy = ny0 + dy * step
        if cy < 0 or cy >= MapDim: continue
        for dx in 0'i32 .. 1'i32:
          let cx = nx0 + dx * step
          if cx < 0 or cx >= MapDim: continue
          let cs = scoreAtLevel(ws, childLevel, a, cx, cy)
          if childLevel == 0:
            inc leafEval
            if cs > bestScore:
              bestScore = cs
              bestX = cx
              bestY = cy
              bestThetaIdx = a
          else:
            if cs > bestScore:
              heapPush(ws, BnbNode(
                score: cs,
                level: int16(childLevel),
                thetaIdx: node.thetaIdx,
                cx: int16(cx),
                cy: int16(cy)
              ))

  result = Pose2D(
    x: float32(bestX) * MapRes,
    y: float32(bestY) * MapRes,
    theta: ws.angles[bestThetaIdx],
    score: bestScore,
    nodesPopped: nodesPopped,
    leafEvaluated: leafEval
  )
