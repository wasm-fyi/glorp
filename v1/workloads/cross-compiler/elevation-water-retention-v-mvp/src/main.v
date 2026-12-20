module main

__global (
    heights []int
    levels []int
    heap_cell []int
    heap_level []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Computes fill levels and stormwater storage for tiled terrain with a boundary-seeded priority flood.
@[export: 'benchmark']
fn benchmark() int {
    if heights.len == 0 {
        heights = []int{len: 1792, init: 0}
    }
    if levels.len == 0 {
        levels = []int{len: 1792, init: 0}
    }
    if heap_cell.len == 0 {
        heap_cell = []int{len: 1792, init: 0}
    }
    if heap_level.len == 0 {
        heap_level = []int{len: 1792, init: 0}
    }
  mut digest := 17
  mut storm := 0
  for storm < 16 {
    mut used := 0
    mut cell := 0
    for cell < 1792 {
      mut x := cell % 56
      mut y := cell / 56
      mut height := 30 + (x * 37 + y * 19 + storm * 31) % 35
      height = height + ((x / 7) * (y / 5) * 19 + storm * 13) % 107
      heights[cell] = height
      levels[cell] = 0
      if x == 0 || x == 55 || y == 0 || y == 31 {
        levels[cell] = height
        mut slot := used
        mut sorting := 1
        for slot > 0 && sorting > 0 {
          mut parent := (slot - 1) / 2
          if heap_level[parent] > height {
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
    for used > 0 {
      cell = heap_cell[0]
      mut height := heap_level[0]
      used = used - 1
      mut replacement := heap_cell[used]
      mut priority := heap_level[used]
      mut slot := 0
      mut sorting := 1
      for sorting > 0 {
        mut child := slot * 2 + 1
        if child >= used {
          sorting = 0
        } else {
          if child + 1 < used {
            if heap_level[child + 1] < heap_level[child] {
              child = child + 1
            }
          }
          if heap_level[child] < priority {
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
      mut direction := 0
      for direction < 4 {
        mut neighbor := cell
        if direction == 0 && cell % 56 > 0 {
          neighbor = cell - 1
        } else if direction == 1 && cell % 56 < 55 {
          neighbor = cell + 1
        } else if direction == 2 && cell >= 56 {
          neighbor = cell - 56
        } else if direction == 3 && cell < 1736 {
          neighbor = cell + 56
        }
        if levels[neighbor] == 0 {
          mut cap := heights[neighbor]
          if cap < height {
            cap = height
          }
          levels[neighbor] = cap
          slot = used
          sorting = 1
          for slot > 0 && sorting > 0 {
            mut parent := (slot - 1) / 2
            if heap_level[parent] > cap {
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
    for cell < 1792 {
      digest = mix(digest, levels[cell] - heights[cell])
      cell = cell + 1
    }
    storm = storm + 1
  }
  return digest
}
