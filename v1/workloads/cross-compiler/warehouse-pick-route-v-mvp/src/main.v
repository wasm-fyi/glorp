module main

__global (
    coordinates_x []int
    coordinates_y []int
    distance_map []int
    order_ids []int
    picked []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Builds warehouse picking tours using nearest-neighbor seeding and bounded first-improvement two-opt.
@[export: 'benchmark']
fn benchmark() int {
    if coordinates_x.len == 0 {
        coordinates_x = []int{len: 88, init: 0}
    }
    if coordinates_y.len == 0 {
        coordinates_y = []int{len: 88, init: 0}
    }
    if distance_map.len == 0 {
        distance_map = []int{len: 7744, init: 0}
    }
    if order_ids.len == 0 {
        order_ids = []int{len: 88, init: 0}
    }
    if picked.len == 0 {
        picked = []int{len: 88, init: 0}
    }
  mut digest := 17
  mut wave := 0
  for wave < 18 {
    mut item := 0
    for item < 88 {
      coordinates_x[item] = (item * 31 + (item / 9) * 71 + wave * 17) % 171
      coordinates_y[item] = (item * 19 + (item / 11) * 97 + wave * 31) % 147
      picked[item] = 0
      item = item + 1
    }
    item = 0
    for item < 88 {
      mut other := 0
      for other < 88 {
        mut dx := coordinates_x[item] - coordinates_x[other]
        mut dy := coordinates_y[item] - coordinates_y[other]
        if dx < 0 {
          dx = 0 - dx
        }
        if dy < 0 {
          dy = 0 - dy
        }
        distance_map[item * 88 + other] = dx + dy
        other = other + 1
      }
      item = item + 1
    }
    mut current := 0
    order_ids[0] = current
    picked[current] = 1
    mut pos := 1
    for pos < 88 {
      mut selected := 0
      mut best := 1000
      item = 0
      for item < 88 {
        mut distance := distance_map[current * 88 + item]
        if picked[item] == 0 && distance < best {
          selected = item
          best = distance
        }
        item = item + 1
      }
      order_ids[pos] = selected
      picked[selected] = 1
      current = selected
      pos = pos + 1
    }
    mut iteration := 0
    mut improving := 1
    for iteration < 64 && improving > 0 {
      improving = 0
      mut left := 0
      for left < 86 && improving == 0 {
        mut a := order_ids[left]
        mut b := order_ids[left + 1]
        mut right := left + 2
        for right < 88 && improving == 0 {
          mut c := order_ids[right]
          mut d := order_ids[(right + 1) % 88]
          mut old_cost := distance_map[a * 88 + b] + distance_map[c * 88 + d]
          mut new_cost := distance_map[a * 88 + c] + distance_map[b * 88 + d]
          if new_cost < old_cost {
            mut lo := left + 1
            mut hi := right
            for lo < hi {
              mut swap := order_ids[lo]
              order_ids[lo] = order_ids[hi]
              order_ids[hi] = swap
              lo = lo + 1
              hi = hi - 1
            }
            improving = 1
          }
          right = right + 1
        }
        left = left + 1
      }
      iteration = iteration + 1
    }
    pos = 0
    mut total := 0
    for pos < 88 {
      mut a := order_ids[pos]
      mut b := order_ids[(pos + 1) % 88]
      total = total + distance_map[a * 88 + b]
      digest = mix(digest, a)
      pos = pos + 1
    }
    digest = mix(digest, total)
    wave = wave + 1
  }
  return digest
}
