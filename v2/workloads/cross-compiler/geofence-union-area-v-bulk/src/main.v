module main

__global (
    change_head []int
    event_next []int
    event_lower []int
    event_upper []int
    coverage_units []int
    previous_mask []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Sweeps geofence rectangles to compute union area and boundary length over a raster coordinate domain.
@[export: 'benchmark']
fn benchmark() int {
    if change_head.len == 0 {
        change_head = []int{len: 257, init: 0}
    }
    if event_next.len == 0 {
        event_next = []int{len: 1025, init: 0}
    }
    if event_lower.len == 0 {
        event_lower = []int{len: 1025, init: 0}
    }
    if event_upper.len == 0 {
        event_upper = []int{len: 1025, init: 0}
    }
    if coverage_units.len == 0 {
        coverage_units = []int{len: 192, init: 0}
    }
    if previous_mask.len == 0 {
        previous_mask = []int{len: 192, init: 0}
    }
  mut digest := 17
  mut zone := 0
  for zone < 30 {
    mut x := 0
    for x <= 256 {
      change_head[x] = 0
      x = x + 1
    }
    mut y := 0
    for y < 192 {
      coverage_units[y] = 0
      previous_mask[y] = 0
      y = y + 1
    }
    mut item := 0
    for item < 512 {
      mut left := (item * 73 + (item / 17) * 47 + zone * 37) % 256
      mut lower := (item * 31 + (item / 19) * 13 + zone * 71) % 192
      mut right := left + 1 + (item * 19 + zone * 17) % 27
      mut upper := lower + 1 + (item * 83 + zone * 41) % 19
      if right > 256 {
        right = 256
      }
      if upper > 192 {
        upper = 192
      }
      mut opening := item * 2 + 1
      mut closing := opening + 1
      event_next[opening] = change_head[left]
      event_lower[opening] = lower
      event_upper[opening] = upper
      change_head[left] = opening
      event_next[closing] = change_head[right]
      event_lower[closing] = lower
      event_upper[closing] = upper
      change_head[right] = closing
      item = item + 1
    }
    mut area := 0
    mut perimeter := 0
    x = 0
    for x <= 256 {
      mut event_id := change_head[x]
      for event_id > 0 {
        y = event_lower[event_id]
        mut upper := event_upper[event_id]
        mut direction := 1
        if event_id % 2 == 0 {
          direction = -1
        }
        for y < upper {
          coverage_units[y] = coverage_units[y] + direction
          y = y + 1
        }
        event_id = event_next[event_id]
      }
      y = 0
      mut below := 0
      for y < 192 {
        mut state := 0
        if coverage_units[y] > 0 {
          state = 1
        }
        if state != below {
          perimeter = perimeter + 1
        }
        if state != previous_mask[y] {
          perimeter = perimeter + 1
        }
        previous_mask[y] = state
        below = state
        area = area + state
        y = y + 1
      }
      perimeter = perimeter + below
      x = x + 1
    }
    digest = mix(digest, area)
    digest = mix(digest, perimeter)
    zone = zone + 1
  }
  return digest
}
