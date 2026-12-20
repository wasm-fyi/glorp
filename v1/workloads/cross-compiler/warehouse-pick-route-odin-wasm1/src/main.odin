package main

coordinates_x: [88]i32
coordinates_y: [88]i32
distance_map: [7744]i32
order_ids: [88]i32
picked: [88]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Builds warehouse picking tours using nearest-neighbor seeding and bounded first-improvement two-opt.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  wave: i32 = 0
  for (wave < 18) {
    item: i32 = 0
    for (item < 88) {
      coordinates_x[item] = (item * 31 + (item / 9) * 71 + wave * 17) % 171
      coordinates_y[item] = (item * 19 + (item / 11) * 97 + wave * 31) % 147
      picked[item] = 0
      item = item + 1
    }
    item = 0
    for (item < 88) {
      other: i32 = 0
      for (other < 88) {
        dx: i32 = coordinates_x[item] - coordinates_x[other]
        dy: i32 = coordinates_y[item] - coordinates_y[other]
        if (dx < 0) {
          dx = 0 - dx
        }
        if (dy < 0) {
          dy = 0 - dy
        }
        distance_map[item * 88 + other] = dx + dy
        other = other + 1
      }
      item = item + 1
    }
    current: i32 = 0
    order_ids[0] = current
    picked[current] = 1
    pos: i32 = 1
    for (pos < 88) {
      selected: i32 = 0
      best: i32 = 1000
      item = 0
      for (item < 88) {
        distance: i32 = distance_map[current * 88 + item]
        if (picked[item] == 0 && distance < best) {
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
    iteration: i32 = 0
    improving: i32 = 1
    for (iteration < 64 && improving > 0) {
      improving = 0
      left: i32 = 0
      for (left < 86 && improving == 0) {
        a: i32 = order_ids[left]
        b: i32 = order_ids[left + 1]
        right: i32 = left + 2
        for (right < 88 && improving == 0) {
          c: i32 = order_ids[right]
          d: i32 = order_ids[(right + 1) % 88]
          old_cost: i32 = distance_map[a * 88 + b] + distance_map[c * 88 + d]
          new_cost: i32 = distance_map[a * 88 + c] + distance_map[b * 88 + d]
          if (new_cost < old_cost) {
            lo: i32 = left + 1
            hi: i32 = right
            for (lo < hi) {
              swap: i32 = order_ids[lo]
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
    total: i32 = 0
    for (pos < 88) {
      a: i32 = order_ids[pos]
      b: i32 = order_ids[(pos + 1) % 88]
      total = total + distance_map[a * 88 + b]
      digest = mix(digest, a)
      pos = pos + 1
    }
    digest = mix(digest, total)
    wave = wave + 1
  }
  return digest
}
