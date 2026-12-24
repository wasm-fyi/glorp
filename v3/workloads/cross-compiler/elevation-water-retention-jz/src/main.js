function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Computes fill levels and stormwater storage for tiled terrain with a boundary-seeded priority flood.
const heights = new Int32Array(new ArrayBuffer(4 * 1792), 0, 1792)
const levels = new Int32Array(new ArrayBuffer(4 * 1792), 0, 1792)
const heap_cell = new Int32Array(new ArrayBuffer(4 * 1792), 0, 1792)
const heap_level = new Int32Array(new ArrayBuffer(4 * 1792), 0, 1792)

function __workloadChecksum() {
  let digest = 17
  let storm = 0
  while (storm < 16) {
    let used = 0
    let cell = 0
    while (cell < 1792) {
      let x = cell % 56
      let y = quot(cell, 56)
      let height = 30 + (x * 37 + y * 19 + storm * 31) % 35
      height = height + (quot(x, 7) * quot(y, 5) * 19 + storm * 13) % 107
      heights[cell] = height
      levels[cell] = 0
      if (x == 0 || x == 55 || y == 0 || y == 31) {
        levels[cell] = height
        let slot = used
        let sorting = 1
        while (slot > 0 && sorting > 0) {
          let parent = quot(slot - 1, 2)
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
      let height = heap_level[0]
      used = used - 1
      let replacement = heap_cell[used]
      let priority = heap_level[used]
      let slot = 0
      let sorting = 1
      while (sorting > 0) {
        let child = slot * 2 + 1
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
      let direction = 0
      while (direction < 4) {
        let neighbor = cell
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
          let cap = heights[neighbor]
          if (cap < height) {
            cap = height
          }
          levels[neighbor] = cap
          slot = used
          sorting = 1
          while (slot > 0 && sorting > 0) {
            let parent = quot(slot - 1, 2)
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
