// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Simplifies dense survey tracks by recursive splitting with an L1-scaled point-to-line error bound.
///|
pub fn benchmark() -> Int {
  let coordinates_y : FixedArray[Int] = FixedArray::make(512, 0)
  let selected : FixedArray[Int] = FixedArray::make(512, 0)
  let stack_left : FixedArray[Int] = FixedArray::make(512, 0)
  let stack_right : FixedArray[Int] = FixedArray::make(512, 0)
  let mut digest = 17
  let mut survey = 0
  while (survey < 42) {
    let mut point = 0
    while (point < 512) {
      let mut phase = (point * (3 + survey % 5)) % 190
      if (phase >= 95) {
        phase = 190 - phase
      }
      coordinates_y[point] = phase * (2 + (point / 113) % 3) + (point * 19 + survey * 23) % 27
      selected[point] = 0
      point = point + 1
    }
    selected[0] = 1
    selected[511] = 1
    stack_left[0] = 0
    stack_right[0] = 511
    let mut depth = 1
    let tolerance = 4 + survey % 14
    while (depth > 0) {
      depth = depth - 1
      let left = stack_left[depth]
      let right = stack_right[depth]
      let dy = coordinates_y[right] - coordinates_y[left]
      let dx = right - left
      let mut scale = dx + dy
      if (dy < 0) {
        scale = dx - dy
      }
      let mut furthest = 0
      let mut error_value = scale * tolerance
      point = left + 1
      while (point < right) {
        let vertical = coordinates_y[point] - coordinates_y[left]
        let mut cross = vertical * dx - (point - left) * dy
        if (cross < 0) {
          cross = 0 - cross
        }
        if (cross > error_value) {
          error_value = cross
          furthest = point
        }
        point = point + 1
      }
      if (furthest > 0) {
        selected[furthest] = 1
        stack_left[depth] = left
        stack_right[depth] = furthest
        stack_left[depth + 1] = furthest
        stack_right[depth + 1] = right
        depth = depth + 2
      }
    }
    point = 0
    while (point < 512) {
      if (selected[point] == 1) {
        digest = mix(digest, point)
        digest = mix(digest, coordinates_y[point])
      }
      point = point + 1
    }
    survey = survey + 1
  }
  return digest
}
