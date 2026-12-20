module main

__global (
    min_x []int
    max_x []int
    min_y []int
    max_y []int
    pending []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Builds a static bounding-volume tree and enumerates candidate occluders for fixed-point visibility rays.
@[export: 'benchmark']
fn benchmark() int {
    if min_x.len == 0 {
        min_x = []int{len: 512, init: 0}
    }
    if max_x.len == 0 {
        max_x = []int{len: 512, init: 0}
    }
    if min_y.len == 0 {
        min_y = []int{len: 512, init: 0}
    }
    if max_y.len == 0 {
        max_y = []int{len: 512, init: 0}
    }
    if pending.len == 0 {
        pending = []int{len: 512, init: 0}
    }
  mut digest := 17
  mut scene := 0
  for scene < 26 {
    mut item := 0
    for item < 256 {
      mut sector_x := (item / 16) % 4
      mut sector_y := (item / 64) % 4
      mut x := sector_x * 128 + (item * 97 + scene * 71) % 113
      mut y := sector_y * 128 + (item * 71 + scene * 97) % 113
      min_x[256 + item] = x
      min_y[256 + item] = y
      max_x[256 + item] = x + 4 + (item * 43 + scene * 17) % 29
      max_y[256 + item] = y + 4 + (item * 37 + scene * 23) % 25
      item = item + 1
    }
    mut node_id := 255
    for node_id > 0 {
      mut left := 2 * node_id
      mut right := left + 1
      min_x[node_id] = min_x[left]
      min_y[node_id] = min_y[left]
      max_x[node_id] = max_x[left]
      max_y[node_id] = max_y[left]
      if min_x[right] < min_x[node_id] {
        min_x[node_id] = min_x[right]
      }
      if min_y[right] < min_y[node_id] {
        min_y[node_id] = min_y[right]
      }
      if max_x[right] > max_x[node_id] {
        max_x[node_id] = max_x[right]
      }
      if max_y[right] > max_y[node_id] {
        max_y[node_id] = max_y[right]
      }
      node_id = node_id - 1
    }
    mut ray_id := 0
    for ray_id < 320 {
      mut x := (ray_id * 29 + scene * 47) % 99
      mut y := (ray_id * 31 + scene * 67 + (ray_id / 17) * 13) % 512
      mut slope := (ray_id * 53 + scene * 23) % 145 - 72
      mut hits := 0
      mut hit_ids := 0
      pending[0] = 1
      mut depth := 1
      for depth > 0 {
        depth = depth - 1
        node_id = pending[depth]
        mut start_x := min_x[node_id]
        mut stop_x := max_x[node_id]
        if x > start_x {
          start_x = x
        }
        if start_x <= stop_x {
          mut at_start := 64 * y + slope * (start_x - x)
          mut at_stop := 64 * y + slope * (stop_x - x)
          mut bottom := at_start
          mut top := at_stop
          if at_start > at_stop {
            bottom = at_stop
            top = at_start
          }
          if top >= 64 * min_y[node_id] && bottom <= 64 * max_y[node_id] {
            if node_id >= 256 {
              hits = hits + 1
              hit_ids = hit_ids + node_id - 255
            } else {
              pending[depth] = 2 * node_id + 1
              pending[depth + 1] = 2 * node_id
              depth = depth + 2
            }
          }
        }
      }
      digest = mix(digest, hits)
      digest = mix(digest, hit_ids)
      ray_id = ray_id + 1
    }
    scene = scene + 1
  }
  return digest
}
