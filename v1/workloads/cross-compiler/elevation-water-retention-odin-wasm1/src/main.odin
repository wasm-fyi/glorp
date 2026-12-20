package main

heights: [1792]i32
levels: [1792]i32
heap_cell: [1792]i32
heap_level: [1792]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Computes fill levels and stormwater storage for tiled terrain with a boundary-seeded priority flood.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  storm: i32 = 0
  for (storm < 16) {
    used: i32 = 0
    cell: i32 = 0
    for (cell < 1792) {
      x: i32 = cell % 56
      y: i32 = cell / 56
      height: i32 = 30 + (x * 37 + y * 19 + storm * 31) % 35
      height = height + ((x / 7) * (y / 5) * 19 + storm * 13) % 107
      heights[cell] = height
      levels[cell] = 0
      if (x == 0 || x == 55 || y == 0 || y == 31) {
        levels[cell] = height
        slot: i32 = used
        sorting: i32 = 1
        for (slot > 0 && sorting > 0) {
          parent: i32 = (slot - 1) / 2
          if (heap_level[parent] > height) {
            heap_level[slot] = heap_level[parent]
            heap_cell[slot] = heap_cell[parent]
            slot = parent
          } else {
            sorting = 0
          }
        }
        heap_level[slot] = height
        heap_cell[slot] = cell
        used = used + 1
      }
      cell = cell + 1
    }
    for (used > 0) {
      cell = heap_cell[0]
      height: i32 = heap_level[0]
      used = used - 1
      replacement: i32 = heap_cell[used]
      priority: i32 = heap_level[used]
      slot: i32 = 0
      sorting: i32 = 1
      for (sorting > 0) {
        child: i32 = slot * 2 + 1
        if (child >= used) {
          sorting = 0
        } else {
          if (child + 1 < used) {
            if (heap_level[child + 1] < heap_level[child]) {
              child = child + 1
            }
          }
          if (heap_level[child] < priority) {
            heap_level[slot] = heap_level[child]
            heap_cell[slot] = heap_cell[child]
            slot = child
          } else {
            sorting = 0
          }
        }
      }
      heap_level[slot] = priority
      heap_cell[slot] = replacement
      direction: i32 = 0
      for (direction < 4) {
        neighbor: i32 = cell
        if (direction == 0 && cell % 56 > 0) {
          neighbor = cell - 1
        } else if (direction == 1 && cell % 56 < 55) {
          neighbor = cell + 1
        } else if (direction == 2 && cell >= 56) {
          neighbor = cell - 56
        } else if (direction == 3 && cell < 1736) {
          neighbor = cell + 56
        }
        if (levels[neighbor] == 0) {
          cap: i32 = heights[neighbor]
          if (cap < height) {
            cap = height
          }
          levels[neighbor] = cap
          slot = used
          sorting = 1
          for (slot > 0 && sorting > 0) {
            parent: i32 = (slot - 1) / 2
            if (heap_level[parent] > cap) {
              heap_level[slot] = heap_level[parent]
              heap_cell[slot] = heap_cell[parent]
              slot = parent
            } else {
              sorting = 0
            }
          }
          heap_level[slot] = cap
          heap_cell[slot] = neighbor
          used = used + 1
        }
        direction = direction + 1
      }
    }
    cell = 0
    for (cell < 1792) {
      digest = mix(digest, levels[cell] - heights[cell])
      cell = cell + 1
    }
    storm = storm + 1
  }
  return digest
}
