package main

x_values: [768]i32
y_values: [768]i32
bucket_head: [1024]i32
bucket_next: [769]i32
hull_stack: [1536]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Constructs convex parcel boundaries using an integer monotone-chain hull over bucket-sorted survey points.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  parcel: i32 = 0
  for (parcel < 26) {
    x: i32 = 0
    for (x < 1024) {
      bucket_head[x] = 0
      x = x + 1
    }
    point: i32 = 1
    for (point <= 768) {
      x = (point * 89 + parcel * 31) % 1024
      bucket_next[point] = bucket_head[x]
      bucket_head[x] = point
      point = point + 1
    }
    x = 0
    point = 0
    for (x < 1024) {
      candidate: i32 = bucket_head[x]
      if (candidate > 0) {
        x_values[point] = x
        y_values[point] = (candidate * 83 + (candidate / 17) * 59 + parcel * 23) % 1024
        point = point + 1
      }
      x = x + 1
    }
    used: i32 = 0
    pass_id: i32 = 0
    for (pass_id < 2) {
      c: i32 = 0
      threshold: i32 = used
      for (c < point) {
        i: i32 = c
        if (pass_id > 0) {
          i = point - c - 1
        }
        dropping: i32 = 1
        for (used >= threshold + 2 && dropping > 0) {
          a: i32 = hull_stack[used - 2]
          b: i32 = hull_stack[used - 1]
          turn: i32 = (x_values[b] - x_values[a]) * (y_values[i] - y_values[a]) - (y_values[b] - y_values[a]) * (x_values[i] - x_values[a])
          if (turn <= 0) {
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
    i: i32 = 0
    area2: i32 = 0
    for (i < used) {
      current: i32 = hull_stack[i]
      successor: i32 = hull_stack[(i + 1) % used]
      area2 = area2 + x_values[current] * y_values[successor] - y_values[current] * x_values[successor]
      i = i + 1
    }
    digest = mix(digest, used)
    digest = mix(digest, area2)
    parcel = parcel + 1
  }
  return digest
}
