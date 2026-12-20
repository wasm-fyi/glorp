{.push checks: off.}

import rtree, scene

var gScene: SceneManager

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc fnv1aU64(hIn: uint64, v: uint64): uint64 {.inline.} =
  var h = hIn
  for s in 0 ..< 8:
    h = (h xor ((v shr uint64(s * 8)) and 0xff'u64)) * 1099511628211'u64
  h

proc populateScene(rng: var uint64) =
  gScene.itemCount = MaxItems
  for i in 0'i32 ..< MaxItems:
    let r1 = splitmix64(rng)
    let r2 = splitmix64(rng)
    let x = float32(r1 and 2047'u64)
    let y = float32((r1 shr 16) and 2047'u64)
    let w = float32(20 + int32((r2) and 127'u64))
    let h = float32(16 + int32((r2 shr 12) and 127'u64))
    let k = ShapeKind(i and 3)
    let minDim = if w < h: w else: h
    let cornerR = minDim * 0.25'f32
    let z = int32(((r2 shr 24) and 1023'u64)) - 256'i32
    gScene.items[i] = SceneItem(
      id: i,
      kind: k,
      bounds: AABB(minX: x, minY: y, maxX: x + w, maxY: y + h),
      zOrder: z,
      cornerR: cornerR,
      visible: ((r2 shr 40) and 15'u64) != 0'u64,
      pointerEnabled: ((r2 shr 44) and 7'u64) != 0'u64
    )

proc bruteForceHit(px, py: float32): int32 =
  var bestId = -1'i32
  var bestZ = -2147483647'i32
  for i in 0'i32 ..< gScene.itemCount:
    let it = gScene.items[i]
    if it.visible and it.pointerEnabled:
      if it.zOrder > bestZ or (it.zOrder == bestZ and i > bestId):
        if shapeContains(it, px, py):
          bestZ = it.zOrder
          bestId = i
  bestId

proc benchmark*(): uint64 {.exportc.} =
  var rng = 0x123456789abcdef0'u64
  var hash = 14695981039346656037'u64

  populateScene(rng)
  if not rebuildTree(gScene):
    return 0xDEAD0001'u64

  # Verify R-Tree hitTest matches brute-force scan across 48 test points
  for t in 0 ..< 48:
    let r = splitmix64(rng)
    let px = float32(r and 2047'u64) + 0.5'f32
    let py = float32((r shr 16) and 2047'u64) + 0.5'f32
    let rtHit = hitTest(gScene, px, py)
    let bfHit = bruteForceHit(px, py)
    if rtHit != bfHit:
      return 0xDEAD0002'u64
    hash = fnv1aU64(hash, uint64(uint32(rtHit)))

  # Sweep 36 viewport windows, cull & z-order sort, plus pointer hit-testing
  for step in 0 ..< 36:
    let vx = float32((step * 97) mod 1800)
    let vy = float32((step * 131) mod 1800)
    let view = AABB(minX: vx, minY: vy, maxX: vx + 480.0'f32, maxY: vy + 320.0'f32)
    let nVis = cullViewport(gScene, view)
    hash = fnv1aU64(hash, uint64(nVis))

    var prevZ = -2147483647'i32
    for i in 0'i32 ..< nVis:
      let id = gScene.culled[i]
      let z = gScene.items[id].zOrder
      if z < prevZ:
        return 0xDEAD0003'u64
      prevZ = z
      hash = fnv1aU64(hash, uint64(id) or (uint64(uint32(z)) shl 32))

    # 12 pointer probes inside current viewport
    for p in 0 ..< 12:
      let r = splitmix64(rng)
      let px = vx + float32(r mod 480'u64)
      let py = vy + float32((r shr 16) mod 320'u64)
      let hit = hitTest(gScene, px, py)
      hash = fnv1aU64(hash, uint64(uint32(hit)))

    # Mutate 16 items and insert dynamically or rebuild every 9 frames
    for m in 0 ..< 16:
      let idx = int32((step * 16 + m) mod MaxItems)
      let dx = float32(((step + m) and 15) - 7) * 4.0'f32
      let dy = float32(((step * 3 + m) and 15) - 7) * 4.0'f32
      gScene.items[idx].bounds.minX += dx
      gScene.items[idx].bounds.maxX += dx
      gScene.items[idx].bounds.minY += dy
      gScene.items[idx].bounds.maxY += dy
      gScene.items[idx].zOrder += int32((m and 3) - 1)
    if (step mod 9) == 8:
      if not rebuildTree(gScene):
        return 0xDEAD0004'u64

  hash
