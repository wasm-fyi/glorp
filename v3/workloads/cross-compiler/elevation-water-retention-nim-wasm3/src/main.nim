{.push checks: off.}

var heights: array[1792, int32]
var levels: array[1792, int32]
var heap_cell: array[1792, int32]
var heap_level: array[1792, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Computes fill levels and stormwater storage for tiled terrain with a boundary-seeded priority flood.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var storm: int32 = 0
  while (storm < 16):
    var used: int32 = 0
    var cell: int32 = 0
    while (cell < 1792):
      var x: int32 = cell mod 56
      var y: int32 = cell div 56
      var height: int32 = 30 + (x * 37 + y * 19 + storm * 31) mod 35
      height = height + ((x div 7) * (y div 5) * 19 + storm * 13) mod 107
      heights[cell] = height
      levels[cell] = 0
      if (x == 0 or x == 55 or y == 0 or y == 31):
        levels[cell] = height
        var slot: int32 = used
        var sorting: int32 = 1
        while (slot > 0 and sorting > 0):
          var parent: int32 = (slot - 1) div 2
          if (heap_level[parent] > height):
            heap_level[slot] = heap_level[parent]
            heap_cell[slot] = heap_cell[parent]
            slot = parent
          else:
            sorting = 0
        heap_level[slot] = height
        heap_cell[slot] = cell
        used = used + 1
      cell = cell + 1
    while (used > 0):
      cell = heap_cell[0]
      var height: int32 = heap_level[0]
      used = used - 1
      var replacement: int32 = heap_cell[used]
      var priority: int32 = heap_level[used]
      var slot: int32 = 0
      var sorting: int32 = 1
      while (sorting > 0):
        var child: int32 = slot * 2 + 1
        if (child >= used):
          sorting = 0
        else:
          if (child + 1 < used):
            if (heap_level[child + 1] < heap_level[child]):
              child = child + 1
          if (heap_level[child] < priority):
            heap_level[slot] = heap_level[child]
            heap_cell[slot] = heap_cell[child]
            slot = child
          else:
            sorting = 0
      heap_level[slot] = priority
      heap_cell[slot] = replacement
      var direction: int32 = 0
      while (direction < 4):
        var neighbor: int32 = cell
        if (direction == 0 and cell mod 56 > 0):
          neighbor = cell - 1
        elif (direction == 1 and cell mod 56 < 55):
          neighbor = cell + 1
        elif (direction == 2 and cell >= 56):
          neighbor = cell - 56
        elif (direction == 3 and cell < 1736):
          neighbor = cell + 56
        if (levels[neighbor] == 0):
          var cap: int32 = heights[neighbor]
          if (cap < height):
            cap = height
          levels[neighbor] = cap
          slot = used
          sorting = 1
          while (slot > 0 and sorting > 0):
            var parent: int32 = (slot - 1) div 2
            if (heap_level[parent] > cap):
              heap_level[slot] = heap_level[parent]
              heap_cell[slot] = heap_cell[parent]
              slot = parent
            else:
              sorting = 0
          heap_level[slot] = cap
          heap_cell[slot] = neighbor
          used = used + 1
        direction = direction + 1
    cell = 0
    while (cell < 1792):
      digest = mix(digest, levels[cell] - heights[cell])
      cell = cell + 1
    storm = storm + 1
  return digest
