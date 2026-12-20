// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Estimates camera translation from sparse feature correspondences with bounded-consensus scoring and a robust refinement.
///|
pub fn benchmark() -> Int {
  let delta_x : FixedArray[Int] = FixedArray::make(288, 0)
  let delta_y : FixedArray[Int] = FixedArray::make(288, 0)
  let mut digest = 17
  let mut frame = 0
  while (frame < 34) {
    let original_x = (frame * 17 + 41) % 73 - 36
    let original_y = (frame * 19 + 71) % 85 - 42
    let mut i = 0
    while (i < 288) {
      let mut nx = (i * 37 + frame * 31 + (i / 17) * 19) % 11 - 5
      let mut ny = (i * 47 + frame * 43 + (i / 19) * 31) % 13 - 6
      if ((i * 71 + frame * 13) % 97 < 27) {
        nx = (i * 71 + frame * 13) % 119 - 59
        ny = (i * 37 + frame * 73) % 139 - 69
      }
      delta_x[i] = original_x + nx
      delta_y[i] = original_y + ny
      i = i + 1
    }
    let mut trial = 0
    let mut inlier_best = 0
    let mut cost_best = 10000000
    let mut pick_x = 0
    let mut pick_y = 0
    while (trial < 80) {
      let candidate = (trial * 71 + frame * 31) % 288
      let x = delta_x[candidate]
      let y = delta_y[candidate]
      let mut count = 0
      let mut cost = 0
      i = 0
      while (i < 288) {
        let dx = delta_x[i] - x
        let dy = delta_y[i] - y
        let error_value = dx * dx + dy * dy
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
    let mut sum_x = 0
    let mut sum_y = 0
    i = 0
    while (i < 288) {
      let x = delta_x[i]
      let y = delta_y[i]
      let dx = x - pick_x
      let dy = y - pick_y
      if (dx * dx + dy * dy <= 113) {
        sum_x = sum_x + x
        sum_y = sum_y + y
      }
      i = i + 1
    }
    let center_x = sum_x / inlier_best
    let center_y = sum_y / inlier_best
    digest = mix(digest, center_x + 1024)
    digest = mix(digest, center_y + 1024)
    digest = mix(digest, inlier_best)
    digest = mix(digest, cost_best)
    frame = frame + 1
  }
  return digest
}
