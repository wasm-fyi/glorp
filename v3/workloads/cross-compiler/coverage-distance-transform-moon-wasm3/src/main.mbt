// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes.
///|
pub fn benchmark() -> Int {
  let base_map : FixedArray[Int] = FixedArray::make(3072, 0)
  let horizontal : FixedArray[Int] = FixedArray::make(3072, 0)
  let result_map : FixedArray[Int] = FixedArray::make(3072, 0)
  let ridge : FixedArray[Int] = FixedArray::make(64, 0)
  let boundary : FixedArray[Int] = FixedArray::make(64, 0)
  let mut digest = 17
  let mut district = 0
  while (district < 22) {
    let mut x = 0
    while (x < 3072) {
      base_map[x] = 16384
      if ((x * 97 + (x / 29) * 43 + 17 * district) % 199 < 4) {
        base_map[x] = 0
      }
      x = x + 1
    }
    let mut axis = 0
    while (axis < 2) {
      let mut lines = 48
      let mut span = 64
      let mut stride = 1
      if (axis == 1) {
        lines = 64
        span = 48
        stride = 64
      }
      let mut line_id = 0
      while (line_id < lines) {
        let mut origin = line_id * 64
        if (axis == 1) {
          origin = line_id
        }
        let mut size = 1
        ridge[0] = 0
        boundary[0] = -16384
        let mut pos = 1
        while (pos < span) {
          let p = origin + pos * stride
          let mut current = base_map[p]
          if (axis == 1) {
            current = horizontal[p]
          }
          let mut start_at = 0
          let mut searching = 1
          while (searching > 0) {
            let prior = ridge[size - 1]
            let q = origin + prior * stride
            let mut previous = base_map[q]
            if (axis == 1) {
              previous = horizontal[q]
            }
            let numerator = current + pos * pos - previous - prior * prior
            let denominator = 2 * (pos - prior)
            start_at = numerator / denominator
            if (numerator > 0 && numerator % denominator > 0) {
              start_at = start_at + 1
            }
            if (start_at > boundary[size - 1]) {
              searching = 0
            } else {
              size = size - 1
            }
          }
          ridge[size] = pos
          boundary[size] = start_at
          size = size + 1
          pos = pos + 1
        }
        let mut v = 0
        pos = 0
        while (pos < span) {
          let mut next_id = v + 1
          let mut choosing = 1
          while (next_id < size && choosing > 0) {
            if (boundary[next_id] <= pos) {
              v = next_id
              next_id = next_id + 1
            } else {
              choosing = 0
            }
          }
          let source_id = ridge[v]
          let delta = pos - source_id
          let q = origin + source_id * stride
          let p = origin + pos * stride
          if (axis == 0) {
            horizontal[p] = base_map[q] + delta * delta
          } else {
            result_map[p] = horizontal[q] + delta * delta
          }
          pos = pos + 1
        }
        line_id = line_id + 1
      }
      axis = axis + 1
    }
    x = 0
    while (x < 3072) {
      digest = mix(digest, result_map[x])
      x = x + 1
    }
    district = district + 1
  }
  return digest
}
