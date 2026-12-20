type
  TileKind* = enum
    tkWall = 0
    tkRoomFloor = 1
    tkCorridor = 2
    tkDoor = 3
    tkStairsUp = 4
    tkStairsDown = 5

  Rect* = object
    x*, y*, w*, h*: int32

  Room* = object
    x*, y*, w*, h*: int32
    cx*, cy*: int32

  BspNode* = object
    bounds*: Rect
    left*: int32
    right*: int32
    roomIdx*: int32

  DungeonMap* = object
    w*, h*: int32
    tiles*: seq[uint8]
    rooms*: seq[Room]
    nodes*: seq[BspNode]
    doorCount*: int32

  Rng* = object
    state*: uint64

proc initRng*(seed: uint64): Rng =
  result.state = if seed == 0: 0x9E3779B97F4A7C15'u64 else: seed

proc nextU64*(r: var Rng): uint64 {.inline.} =
  var x = r.state
  x = x xor (x shl 13)
  x = x xor (x shr 7)
  x = x xor (x shl 17)
  r.state = x
  result = x

proc randRange*(r: var Rng; lo, hi: int32): int32 {.inline.} =
  if hi <= lo: return lo
  let span = uint64(hi - lo + 1)
  result = lo + int32(r.nextU64() mod span)

proc setTile*(m: var DungeonMap; x, y: int32; t: TileKind) {.inline.} =
  if x >= 0 and x < m.w and y >= 0 and y < m.h:
    m.tiles[y * m.w + x] = uint8(ord(t))

proc getTile*(m: DungeonMap; x, y: int32): TileKind {.inline.} =
  if x < 0 or x >= m.w or y < 0 or y >= m.h:
    return tkWall
  result = TileKind(m.tiles[y * m.w + x])

proc splitBsp(m: var DungeonMap; nodeIdx: int32; minLeafSize, maxLeafSize: int32; depth: int32; rng: var Rng) =
  let b = m.nodes[nodeIdx].bounds
  if depth >= 6 or (b.w <= maxLeafSize and b.h <= maxLeafSize and (b.w < minLeafSize * 2 and b.h < minLeafSize * 2)):
    return

  var splitHoriz = (rng.nextU64() and 1) == 0
  if float32(b.w) > float32(b.h) * 1.25'f32:
    splitHoriz = false
  elif float32(b.h) > float32(b.w) * 1.25'f32:
    splitHoriz = true

  let maxSpan = if splitHoriz: b.h - minLeafSize else: b.w - minLeafSize
  if maxSpan < minLeafSize:
    # Try the perpendicular axis before giving up
    splitHoriz = not splitHoriz
    let altMax = if splitHoriz: b.h - minLeafSize else: b.w - minLeafSize
    if altMax < minLeafSize:
      return

  let split = rng.randRange(minLeafSize, if splitHoriz: b.h - minLeafSize else: b.w - minLeafSize)

  var leftRect, rightRect: Rect
  if splitHoriz:
    leftRect = Rect(x: b.x, y: b.y, w: b.w, h: split)
    rightRect = Rect(x: b.x, y: b.y + split, w: b.w, h: b.h - split)
  else:
    leftRect = Rect(x: b.x, y: b.y, w: split, h: b.h)
    rightRect = Rect(x: b.x + split, y: b.y, w: b.w - split, h: b.h)

  let leftIdx = int32(m.nodes.len)
  m.nodes.add(BspNode(bounds: leftRect, left: -1, right: -1, roomIdx: -1))
  let rightIdx = int32(m.nodes.len)
  m.nodes.add(BspNode(bounds: rightRect, left: -1, right: -1, roomIdx: -1))

  m.nodes[nodeIdx].left = leftIdx
  m.nodes[nodeIdx].right = rightIdx

  m.splitBsp(leftIdx, minLeafSize, maxLeafSize, depth + 1, rng)
  m.splitBsp(rightIdx, minLeafSize, maxLeafSize, depth + 1, rng)

proc buildBspRooms*(w, h: int32; minLeaf, maxLeaf: int32; rng: var Rng): DungeonMap =
  result.w = w
  result.h = h
  result.tiles = newSeq[uint8](int(w * h))
  result.rooms = newSeqOfCap[Room](32)
  result.nodes = newSeqOfCap[BspNode](64)
  result.doorCount = 0

  # Leave 1-tile outer rock perimeter
  let rootRect = Rect(x: 1, y: 1, w: w - 2, h: h - 2)
  result.nodes.add(BspNode(bounds: rootRect, left: -1, right: -1, roomIdx: -1))
  result.splitBsp(0, minLeaf, maxLeaf, 0, rng)

  for i in 0 ..< result.nodes.len:
    if result.nodes[i].left < 0 and result.nodes[i].right < 0:
      let b = result.nodes[i].bounds
      let maxRw = max(4'i32, b.w - 2)
      let maxRh = max(4'i32, b.h - 2)
      let minRw = min(maxRw, max(4'i32, b.w div 2))
      let minRh = min(maxRh, max(4'i32, b.h div 2))
      let rw = rng.randRange(minRw, maxRw)
      let rh = rng.randRange(minRh, maxRh)
      let rx = rng.randRange(b.x + 1, b.x + b.w - rw - 1)
      let ry = rng.randRange(b.y + 1, b.y + b.h - rh - 1)
      let room = Room(
        x: rx, y: ry, w: rw, h: rh,
        cx: rx + rw div 2, cy: ry + rh div 2
      )
      let rIdx = int32(result.rooms.len)
      result.rooms.add(room)
      result.nodes[i].roomIdx = rIdx
      for yy in ry ..< ry + rh:
        for xx in rx ..< rx + rw:
          result.setTile(xx, yy, tkRoomFloor)
