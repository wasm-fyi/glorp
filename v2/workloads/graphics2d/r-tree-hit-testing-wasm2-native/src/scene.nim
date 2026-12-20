{.push checks: off.}

import rtree

const MaxItems* = 640

type
  ShapeKind* = enum
    skRect = 0
    skRoundedRect = 1
    skCircle = 2
    skDiamond = 3

  SceneItem* = object
    id*: int32
    kind*: ShapeKind
    bounds*: AABB
    zOrder*: int32
    cornerR*: float32
    visible*: bool
    pointerEnabled*: bool

  SceneManager* = object
    items*: array[MaxItems, SceneItem]
    itemCount*: int32
    tree*: RTree
    culled*: array[MaxItems, int32]
    tmpSort*: array[MaxItems, int32]

proc sqrtf32(x: float32): float32 {.importc: "sqrtf", header: "<math.h>".}

proc shapeContains*(item: SceneItem, px, py: float32): bool {.inline.} =
  if not aabbContains(item.bounds, px, py):
    return false
  case item.kind
  of skRect:
    return true
  of skCircle:
    let cx = 0.5'f32 * (item.bounds.minX + item.bounds.maxX)
    let cy = 0.5'f32 * (item.bounds.minY + item.bounds.maxY)
    let rx = 0.5'f32 * (item.bounds.maxX - item.bounds.minX)
    let ry = 0.5'f32 * (item.bounds.maxY - item.bounds.minY)
    if rx <= 0.0'f32 or ry <= 0.0'f32: return false
    let nx = (px - cx) / rx
    let ny = (py - cy) / ry
    return nx * nx + ny * ny <= 1.0'f32
  of skRoundedRect:
    let cx = 0.5'f32 * (item.bounds.minX + item.bounds.maxX)
    let cy = 0.5'f32 * (item.bounds.minY + item.bounds.maxY)
    let hx = 0.5'f32 * (item.bounds.maxX - item.bounds.minX)
    let hy = 0.5'f32 * (item.bounds.maxY - item.bounds.minY)
    let r = item.cornerR
    let dx = (if px > cx: px - cx else: cx - px) - (hx - r)
    let dy = (if py > cy: py - cy else: cy - py) - (hy - r)
    let qx = if dx > 0.0'f32: dx else: 0.0'f32
    let qy = if dy > 0.0'f32: dy else: 0.0'f32
    let inside = if dx > dy: dx else: dy
    let minIn = if inside < 0.0'f32: inside else: 0.0'f32
    return sqrtf32(qx * qx + qy * qy) + minIn <= r
  of skDiamond:
    let cx = 0.5'f32 * (item.bounds.minX + item.bounds.maxX)
    let cy = 0.5'f32 * (item.bounds.minY + item.bounds.maxY)
    let hx = 0.5'f32 * (item.bounds.maxX - item.bounds.minX)
    let hy = 0.5'f32 * (item.bounds.maxY - item.bounds.minY)
    if hx <= 0.0'f32 or hy <= 0.0'f32: return false
    let nx = (if px > cx: px - cx else: cx - px) / hx
    let ny = (if py > cy: py - cy else: cy - py) / hy
    return nx + ny <= 1.0'f32

proc rebuildTree*(sm: var SceneManager): bool =
  initRTree(sm.tree)
  for i in 0'i32 ..< sm.itemCount:
    if sm.items[i].visible:
      if not insert(sm.tree, sm.items[i].bounds, i, sm.items[i].zOrder):
        return false
  true

proc sortByZOrder(sm: var SceneManager, n: int32) =
  # Shell sort by (zOrder, id) ascending
  var gap = n shr 1
  while gap > 0:
    for i in gap ..< n:
      let key = sm.culled[i]
      let keyZ = sm.items[key].zOrder
      var j = i
      while j >= gap:
        let prev = sm.culled[j - gap]
        let prevZ = sm.items[prev].zOrder
        if prevZ > keyZ or (prevZ == keyZ and prev > key):
          sm.culled[j] = prev
          j -= gap
        else:
          break
      sm.culled[j] = key
    gap = gap shr 1

proc cullViewport*(sm: var SceneManager, view: AABB): int32 =
  let rawPtr = cast[ptr UncheckedArray[int32]](addr sm.culled[0])
  let n = queryViewport(sm.tree, view, rawPtr, MaxItems)
  if n > 1:
    sortByZOrder(sm, n)
  n

proc hitTest*(sm: var SceneManager, px, py: float32): int32 =
  var stack: array[StackCap, int32]
  var sp = 0'i32
  var bestId = -1'i32
  var bestZ = -2147483647'i32

  if sm.tree.root < 0 or not aabbContains(sm.tree.nodes[sm.tree.root].bounds, px, py):
    return -1

  stack[sp] = sm.tree.root
  sp += 1

  while sp > 0:
    sp -= 1
    let nid = stack[sp]
    if sm.tree.nodes[nid].maxZ < bestZ:
      continue
    let c = sm.tree.nodes[nid].count
    if sm.tree.nodes[nid].isLeaf:
      for i in 0 ..< c:
        let ez = sm.tree.nodes[nid].entryMaxZ[i]
        let itemId = sm.tree.nodes[nid].entryChild[i]
        if ez > bestZ or (ez == bestZ and itemId > bestId):
          if sm.items[itemId].pointerEnabled and aabbContains(sm.tree.nodes[nid].entryBox[i], px, py):
            if shapeContains(sm.items[itemId], px, py):
              bestZ = ez
              bestId = itemId
    else:
      for i in 0 ..< c:
        if sm.tree.nodes[nid].entryMaxZ[i] >= bestZ and aabbContains(sm.tree.nodes[nid].entryBox[i], px, py):
          if sp < StackCap:
            stack[sp] = sm.tree.nodes[nid].entryChild[i]
            sp += 1
  bestId
