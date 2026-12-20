module main

__global (
    x_values []int
    y_values []int
    bucket_head []int
    bucket_next []int
    hull_stack []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Constructs convex parcel boundaries using an integer monotone-chain hull over bucket-sorted survey points.
@[export: 'benchmark']
fn benchmark() int {
    if x_values.len == 0 {
        x_values = []int{len: 768, init: 0}
    }
    if y_values.len == 0 {
        y_values = []int{len: 768, init: 0}
    }
    if bucket_head.len == 0 {
        bucket_head = []int{len: 1024, init: 0}
    }
    if bucket_next.len == 0 {
        bucket_next = []int{len: 769, init: 0}
    }
    if hull_stack.len == 0 {
        hull_stack = []int{len: 1536, init: 0}
    }
  mut digest := 17
  mut parcel := 0
  for parcel < 26 {
    mut x := 0
    for x < 1024 {
      bucket_head[x] = 0
      x = x + 1
    }
    mut point := 1
    for point <= 768 {
      x = (point * 89 + parcel * 31) % 1024
      bucket_next[point] = bucket_head[x]
      bucket_head[x] = point
      point = point + 1
    }
    x = 0
    point = 0
    for x < 1024 {
      mut candidate := bucket_head[x]
      if candidate > 0 {
        x_values[point] = x
        y_values[point] = (candidate * 83 + (candidate / 17) * 59 + parcel * 23) % 1024
        point = point + 1
      }
      x = x + 1
    }
    mut used := 0
    mut pass_id := 0
    for pass_id < 2 {
      mut c := 0
      mut threshold := used
      for c < point {
        mut i := c
        if pass_id > 0 {
          i = point - c - 1
        }
        mut dropping := 1
        for used >= threshold + 2 && dropping > 0 {
          mut a := hull_stack[used - 2]
          mut b := hull_stack[used - 1]
          mut turn := (x_values[b] - x_values[a]) * (y_values[i] - y_values[a]) - (y_values[b] - y_values[a]) * (x_values[i] - x_values[a])
          if turn <= 0 {
            used = used - 1
          } else {
            dropping = 0
          }
        }
        hull_stack[used] = i
        used = used + 1
        c = c + 1
      }
      used = used - 1
      pass_id = pass_id + 1
    }
    mut i := 0
    mut area2 := 0
    for i < used {
      mut current := hull_stack[i]
      mut successor := hull_stack[(i + 1) % used]
      area2 = area2 + x_values[current] * y_values[successor] - y_values[current] * x_values[successor]
      i = i + 1
    }
    digest = mix(digest, used)
    digest = mix(digest, area2)
    parcel = parcel + 1
  }
  return digest
}
