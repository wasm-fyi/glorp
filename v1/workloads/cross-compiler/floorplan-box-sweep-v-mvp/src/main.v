module main

__global (
    head_at []int
    next_box []int
    right_edge []int
    top_edge []int
    bottom_edge []int
    active_box []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Counts intersecting service zones in building plans with bucketed start events and an active box set.
@[export: 'benchmark']
fn benchmark() int {
    if head_at.len == 0 {
        head_at = []int{len: 256, init: 0}
    }
    if next_box.len == 0 {
        next_box = []int{len: 1025, init: 0}
    }
    if right_edge.len == 0 {
        right_edge = []int{len: 1025, init: 0}
    }
    if top_edge.len == 0 {
        top_edge = []int{len: 1025, init: 0}
    }
    if bottom_edge.len == 0 {
        bottom_edge = []int{len: 1025, init: 0}
    }
    if active_box.len == 0 {
        active_box = []int{len: 1025, init: 0}
    }
  mut digest := 17
  mut floor_id := 0
  for floor_id < 24 {
    mut x := 0
    for x < 256 {
      head_at[x] = 0
      x = x + 1
    }
    mut box := 1
    for box <= 1024 {
      x = ((box * 37 + floor_id * 43) + (box / 13) * 17) % 256
      mut y := (box * 79 + floor_id * 11 + (box % 17) * 7) % 512
      right_edge[box] = x + 2 + (box * 13 + floor_id) % 35
      bottom_edge[box] = y
      top_edge[box] = y + 2 + (box * 11 + floor_id * 17) % 50
      next_box[box] = head_at[x]
      head_at[x] = box
      box = box + 1
    }
    mut active_count := 0
    x = 0
    for x < 256 {
      mut old := 0
      mut kept := 0
      for old < active_count {
        box = active_box[old]
        if right_edge[box] > x {
          active_box[kept] = box
          kept = kept + 1
        }
        old = old + 1
      }
      active_count = kept
      box = head_at[x]
      for box > 0 {
        mut overlaps := 0
        mut covered := 0
        mut i := 0
        for i < active_count {
          mut other := active_box[i]
          mut y_lo := bottom_edge[box]
          mut y_hi := top_edge[box]
          if bottom_edge[other] > y_lo {
            y_lo = bottom_edge[other]
          }
          if top_edge[other] < y_hi {
            y_hi = top_edge[other]
          }
          if y_lo < y_hi {
            overlaps = overlaps + 1
            mut right := right_edge[box]
            if right_edge[other] < right {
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
