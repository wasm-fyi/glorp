package main

var heights [1792]int32
var levels [1792]int32
var heap_cell [1792]int32
var heap_level [1792]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Computes fill levels and stormwater storage for tiled terrain with a boundary-seeded priority flood.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var storm int32 = 0
  for (storm < 16) {
    var used int32 = 0
    var cell int32 = 0
    for (cell < 1792) {
      var x int32 = cell % 56
      var y int32 = cell / 56
      var height int32 = 30 + (x * 37 + y * 19 + storm * 31) % 35
      height = height + ((x / 7) * (y / 5) * 19 + storm * 13) % 107
      heights[cell] = height
      levels[cell] = 0
      if (x == 0 || x == 55 || y == 0 || y == 31) {
        levels[cell] = height
        var slot int32 = used
        var sorting int32 = 1
        for (slot > 0 && sorting > 0) {
          var parent int32 = (slot - 1) / 2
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
      var height int32 = heap_level[0]
      used = used - 1
      var replacement int32 = heap_cell[used]
      var priority int32 = heap_level[used]
      var slot int32 = 0
      var sorting int32 = 1
      for (sorting > 0) {
        var child int32 = slot * 2 + 1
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
      var direction int32 = 0
      for (direction < 4) {
        var neighbor int32 = cell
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
          var cap int32 = heights[neighbor]
          if (cap < height) {
            cap = height
          }
          levels[neighbor] = cap
          slot = used
          sorting = 1
          for (slot > 0 && sorting > 0) {
            var parent int32 = (slot - 1) / 2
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

func main() {}
