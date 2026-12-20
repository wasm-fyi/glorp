module main

__global (
    delta_x []int
    delta_y []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Estimates camera translation from sparse feature correspondences with bounded-consensus scoring and a robust refinement.
@[export: 'benchmark']
fn benchmark() int {
    if delta_x.len == 0 {
        delta_x = []int{len: 288, init: 0}
    }
    if delta_y.len == 0 {
        delta_y = []int{len: 288, init: 0}
    }
  mut digest := 17
  mut frame := 0
  for frame < 34 {
    mut original_x := (frame * 17 + 41) % 73 - 36
    mut original_y := (frame * 19 + 71) % 85 - 42
    mut i := 0
    for i < 288 {
      mut nx := (i * 37 + frame * 31 + (i / 17) * 19) % 11 - 5
      mut ny := (i * 47 + frame * 43 + (i / 19) * 31) % 13 - 6
      if (i * 71 + frame * 13) % 97 < 27 {
        nx = (i * 71 + frame * 13) % 119 - 59
        ny = (i * 37 + frame * 73) % 139 - 69
      }
      delta_x[i] = original_x + nx
      delta_y[i] = original_y + ny
      i = i + 1
    }
    mut trial := 0
    mut inlier_best := 0
    mut cost_best := 10000000
    mut pick_x := 0
    mut pick_y := 0
    for trial < 80 {
      mut candidate := (trial * 71 + frame * 31) % 288
      mut x := delta_x[candidate]
      mut y := delta_y[candidate]
      mut count := 0
      mut cost := 0
      i = 0
      for i < 288 {
        mut dx := delta_x[i] - x
        mut dy := delta_y[i] - y
        mut error_value := dx * dx + dy * dy
        if error_value <= 113 {
          count = count + 1
          cost = cost + error_value
        }
        i = i + 1
      }
      if count > inlier_best || (count == inlier_best && cost < cost_best) {
        inlier_best = count
        cost_best = cost
        pick_x = x
        pick_y = y
      }
      trial = trial + 1
    }
    mut sum_x := 0
    mut sum_y := 0
    i = 0
    for i < 288 {
      mut x := delta_x[i]
      mut y := delta_y[i]
      mut dx := x - pick_x
      mut dy := y - pick_y
      if dx * dx + dy * dy <= 113 {
        sum_x = sum_x + x
        sum_y = sum_y + y
      }
      i = i + 1
    }
    mut center_x := sum_x / inlier_best
    mut center_y := sum_y / inlier_best
    digest = mix(digest, center_x + 1024)
    digest = mix(digest, center_y + 1024)
    digest = mix(digest, inlier_best)
    digest = mix(digest, cost_best)
    frame = frame + 1
  }
  return digest
}
