package main

floor_tree: [4096]i32
ceil_tree: [4096]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Maintains segment-tree minima and maxima for streaming sensor corrections and interval alarm queries.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  station: i32 = 0
  for (station < 28) {
    pos: i32 = 0
    for (pos < 2048) {
      value: i32 = (pos * 113 + (pos / 31) * 73 + station * 19) % 2048
      floor_tree[pos + 2048] = value
      ceil_tree[pos + 2048] = value
      pos = pos + 1
    }
    pos = 2047
    for (pos > 0) {
      lo: i32 = floor_tree[2 * pos]
      hi: i32 = ceil_tree[2 * pos]
      if (floor_tree[2 * pos + 1] < lo) {
        lo = floor_tree[2 * pos + 1]
      }
      if (ceil_tree[2 * pos + 1] > hi) {
        hi = ceil_tree[2 * pos + 1]
      }
      floor_tree[pos] = lo
      ceil_tree[pos] = hi
      pos = pos - 1
    }
    operation: i32 = 0
    for (operation < 4096) {
      if (operation % 3 == 0) {
        pos = 2048 + (operation * 73 + station * 19) % 2048
        value: i32 = (operation * 29 + station * 131 + (operation / 13) * 337) % 2048
        floor_tree[pos] = value
        ceil_tree[pos] = value
        pos = pos / 2
        for (pos > 0) {
          lo: i32 = floor_tree[2 * pos]
          hi: i32 = ceil_tree[2 * pos]
          if (floor_tree[2 * pos + 1] < lo) {
            lo = floor_tree[2 * pos + 1]
          }
          if (ceil_tree[2 * pos + 1] > hi) {
            hi = ceil_tree[2 * pos + 1]
          }
          floor_tree[pos] = lo
          ceil_tree[pos] = hi
          pos = pos / 2
        }
      } else {
        left: i32 = (operation * 79 + station * 89 + (operation / 17) * 189) % 1976
        right: i32 = left + 2 + (operation * 13 + station * 17) % 71
        left = left + 2048
        right = right + 2048
        low: i32 = 2048
        high: i32 = 0
        for (left < right) {
          if (left % 2 == 1) {
            if (floor_tree[left] < low) {
              low = floor_tree[left]
            }
            if (ceil_tree[left] > high) {
              high = ceil_tree[left]
            }
            left = left + 1
          }
          if (right % 2 == 1) {
            right = right - 1
            if (floor_tree[right] < low) {
              low = floor_tree[right]
            }
            if (ceil_tree[right] > high) {
              high = ceil_tree[right]
            }
          }
          left = left / 2
          right = right / 2
        }
        digest = mix(digest, high)
        digest = mix(digest, low)
      }
      operation = operation + 1
    }
    station = station + 1
  }
  return digest
}
