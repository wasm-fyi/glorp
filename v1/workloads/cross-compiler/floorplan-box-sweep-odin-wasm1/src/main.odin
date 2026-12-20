package main

head_at: [256]i32
next_box: [1025]i32
right_edge: [1025]i32
top_edge: [1025]i32
bottom_edge: [1025]i32
active_box: [1025]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Counts intersecting service zones in building plans with bucketed start events and an active box set.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  floor_id: i32 = 0
  for (floor_id < 24) {
    x: i32 = 0
    for (x < 256) {
      head_at[x] = 0
      x = x + 1
    }
    box: i32 = 1
    for (box <= 1024) {
      x = ((box * 37 + floor_id * 43) + (box / 13) * 17) % 256
      y: i32 = (box * 79 + floor_id * 11 + (box % 17) * 7) % 512
      right_edge[box] = x + 2 + (box * 13 + floor_id) % 35
      bottom_edge[box] = y
      top_edge[box] = y + 2 + (box * 11 + floor_id * 17) % 50
      next_box[box] = head_at[x]
      head_at[x] = box
      box = box + 1
    }
    active_count: i32 = 0
    x = 0
    for (x < 256) {
      old: i32 = 0
      kept: i32 = 0
      for (old < active_count) {
        box = active_box[old]
        if (right_edge[box] > x) {
          active_box[kept] = box
          kept = kept + 1
        }
        old = old + 1
      }
      active_count = kept
      box = head_at[x]
      for (box > 0) {
        overlaps: i32 = 0
        covered: i32 = 0
        i: i32 = 0
        for (i < active_count) {
          other: i32 = active_box[i]
          y_lo: i32 = bottom_edge[box]
          y_hi: i32 = top_edge[box]
          if (bottom_edge[other] > y_lo) {
            y_lo = bottom_edge[other]
          }
          if (top_edge[other] < y_hi) {
            y_hi = top_edge[other]
          }
          if (y_lo < y_hi) {
            overlaps = overlaps + 1
            right: i32 = right_edge[box]
            if (right_edge[other] < right) {
              right = right_edge[other]
            }
            covered = covered + (right - x) * (y_hi - y_lo)
          }
          i = i + 1
        }
        digest = mix(digest, overlaps)
        digest = mix(digest, covered)
        active_box[active_count] = box
        active_count = active_count + 1
        box = next_box[box]
      }
      x = x + 1
    }
    floor_id = floor_id + 1
  }
  return digest
}
