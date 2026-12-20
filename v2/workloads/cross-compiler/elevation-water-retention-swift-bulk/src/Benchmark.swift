@_extern(c, "clear_words")
private func bulkClear(_ output: UnsafeMutableRawPointer, _ count: Int)

private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Computes fill levels and stormwater storage for tiled terrain with a boundary-seeded priority flood.
private var heights = InlineArray<1792, Int>(repeating: 0)
private var levels = InlineArray<1792, Int>(repeating: 0)
private var heap_cell = InlineArray<1792, Int>(repeating: 0)
private var heap_level = InlineArray<1792, Int>(repeating: 0)
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var storm = 0
  while (storm < 16) {
    var used = 0
    var cell = 0
    // Initialize contiguous working buffers before processing the records.
    if 1792 > 0 {
      precondition(1792 <= 1792)
      withUnsafeMutablePointer(to: &levels) { target in
        bulkClear(UnsafeMutableRawPointer(target), 1792)
      }
    }
    while (cell < 1792) {
      var x = cell % 56
      var y = cell / 56
      var height = 30 + (x * 37 + y * 19 + storm * 31) % 35
      height = height + ((x / 7) * (y / 5) * 19 + storm * 13) % 107
      heights[cell] = height
      if (x == 0 || x == 55 || y == 0 || y == 31) {
        levels[cell] = height
        var slot = used
        var sorting = 1
        while (slot > 0 && sorting > 0) {
          var parent = (slot - 1) / 2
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
    while (used > 0) {
      cell = heap_cell[0]
      var height = heap_level[0]
      used = used - 1
      var replacement = heap_cell[used]
      var priority = heap_level[used]
      var slot = 0
      var sorting = 1
      while (sorting > 0) {
        var child = slot * 2 + 1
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
      var direction = 0
      while (direction < 4) {
        var neighbor = cell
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
          var cap = heights[neighbor]
          if (cap < height) {
            cap = height
          }
          levels[neighbor] = cap
          slot = used
          sorting = 1
          while (slot > 0 && sorting > 0) {
            var parent = (slot - 1) / 2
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
    while (cell < 1792) {
      digest = mix(digest, levels[cell] - heights[cell])
      cell = cell + 1
    }
    storm = storm + 1
  }
  return digest
}
