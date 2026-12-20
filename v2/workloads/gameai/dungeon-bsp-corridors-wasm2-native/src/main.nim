{.push checks: off.}

import bsp, corridors

proc glorp_heap_reset() {.importc: "glorp_heap_reset".}

proc mix64(hIn, x: uint64): uint64 {.inline.} =
  var h = hIn xor x
  h *= 0x100000001b3'u64
  h = h xor (h shr 33)
  h *= 0xff51afd7ed558ccd'u64
  h = h xor (h shr 33)
  result = h

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 0xcbf29ce484222325'u64

  # Generate 5 roguelike dungeon floors (80x48 each) with escalating BSP depth/density
  for floor in 0 ..< 5:
    var rng = initRng(0x517CC1B727220A95'u64 xor uint64(floor + 1) * 0x9E3779B97F4A7C15'u64)
    let minLeaf = int32(10 - (floor and 1))
    let maxLeaf = int32(18 - floor)
    var dmap = buildBspRooms(80, 48, minLeaf, maxLeaf, rng)
    let stats = linkRoomsWithMstAndLoops(dmap, rng)

    if dmap.rooms.len < 6 or not verifyAllRoomsConnected(dmap):
      return 0xDEAD0001'u64

    h = mix64(h, uint64(dmap.rooms.len))
    h = mix64(h, uint64(stats.mstEdges))
    h = mix64(h, uint64(stats.loopEdges))
    h = mix64(h, uint64(stats.totalCost))
    h = mix64(h, uint64(dmap.doorCount))

    # Fold entire 80x48 tile grid 8 tiles at a time
    var i = 0
    let n = dmap.tiles.len
    while i + 8 <= n:
      let packed =
        uint64(dmap.tiles[i]) or
        (uint64(dmap.tiles[i + 1]) shl 8) or
        (uint64(dmap.tiles[i + 2]) shl 16) or
        (uint64(dmap.tiles[i + 3]) shl 24) or
        (uint64(dmap.tiles[i + 4]) shl 32) or
        (uint64(dmap.tiles[i + 5]) shl 40) or
        (uint64(dmap.tiles[i + 6]) shl 48) or
        (uint64(dmap.tiles[i + 7]) shl 56)
      h = mix64(h, packed)
      i += 8

  result = h
