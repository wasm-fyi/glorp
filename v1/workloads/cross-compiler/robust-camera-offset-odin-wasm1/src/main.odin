package main

delta_x: [288]i32
delta_y: [288]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Estimates camera translation from sparse feature correspondences with bounded-consensus scoring and a robust refinement.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  frame: i32 = 0
  for (frame < 34) {
    original_x: i32 = (frame * 17 + 41) % 73 - 36
    original_y: i32 = (frame * 19 + 71) % 85 - 42
    i: i32 = 0
    for (i < 288) {
      nx: i32 = (i * 37 + frame * 31 + (i / 17) * 19) % 11 - 5
      ny: i32 = (i * 47 + frame * 43 + (i / 19) * 31) % 13 - 6
      if ((i * 71 + frame * 13) % 97 < 27) {
        nx = (i * 71 + frame * 13) % 119 - 59
        ny = (i * 37 + frame * 73) % 139 - 69
      }
      delta_x[i] = original_x + nx
      delta_y[i] = original_y + ny
      i = i + 1
    }
    trial: i32 = 0
    inlier_best: i32 = 0
    cost_best: i32 = 10000000
    pick_x: i32 = 0
    pick_y: i32 = 0
    for (trial < 80) {
      candidate: i32 = (trial * 71 + frame * 31) % 288
      x: i32 = delta_x[candidate]
      y: i32 = delta_y[candidate]
      count: i32 = 0
      cost: i32 = 0
      i = 0
      for (i < 288) {
        dx: i32 = delta_x[i] - x
        dy: i32 = delta_y[i] - y
        error_value: i32 = dx * dx + dy * dy
        if (error_value <= 113) {
          count = count + 1
          cost = cost + error_value
        }
        i = i + 1
      }
      if (count > inlier_best || (count == inlier_best && cost < cost_best)) {
        inlier_best = count
        cost_best = cost
        pick_x = x
        pick_y = y
      }
      trial = trial + 1
    }
    sum_x: i32 = 0
    sum_y: i32 = 0
    i = 0
    for (i < 288) {
      x: i32 = delta_x[i]
      y: i32 = delta_y[i]
      dx: i32 = x - pick_x
      dy: i32 = y - pick_y
      if (dx * dx + dy * dy <= 113) {
        sum_x = sum_x + x
        sum_y = sum_y + y
      }
      i = i + 1
    }
    center_x: i32 = sum_x / inlier_best
    center_y: i32 = sum_y / inlier_best
    digest = mix(digest, center_x + 1024)
    digest = mix(digest, center_y + 1024)
    digest = mix(digest, inlier_best)
    digest = mix(digest, cost_best)
    frame = frame + 1
  }
  return digest
}
