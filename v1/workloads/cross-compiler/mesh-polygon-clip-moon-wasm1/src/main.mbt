// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Clips survey mesh triangles to map tiles and accumulates conserved signed polygon area.
///|
pub fn benchmark() -> Int {
  let x_points : FixedArray[Int] = FixedArray::make(12, 0)
  let y_points : FixedArray[Int] = FixedArray::make(12, 0)
  let next_x : FixedArray[Int] = FixedArray::make(12, 0)
  let next_y : FixedArray[Int] = FixedArray::make(12, 0)
  let mut digest = 17
  let mut tile = 0
  while (tile < 28) {
    let mut triangle = 0
    while (triangle < 576) {
      let mut i = 0
      while (i < 3) {
        x_points[i] = (triangle * 173 + (triangle / 17) * i * 31 + tile * 13 + i * 137) % 384
        y_points[i] = (triangle * 131 + (triangle / 19) * i * 17 + tile * 43 + i * 163) % 384
        i = i + 1
      }
      let mut count = 3
      let mut boundary = 0
      while (boundary < 4 && count > 0) {
        let mut clips = 0
        let axis = boundary % 2
        let mut cutoff = 64
        let mut direction = 1
        if (boundary > 1) {
          cutoff = 320
          direction = -1
        }
        i = 0
        while (i < count) {
          let prior = (i + count - 1) % count
          let mut a = x_points[prior]
          let mut b = x_points[i]
          let mut av = y_points[prior]
          let mut bv = y_points[i]
          if (axis == 1) {
            a = y_points[prior]
            b = y_points[i]
            av = x_points[prior]
            bv = x_points[i]
          }
          let low = (a - cutoff) * direction
          let high = (b - cutoff) * direction
          if ((low < 0 && high >= 0) || (low >= 0 && high < 0)) {
            let other = av + (bv - av) * (cutoff - a) / (b - a)
            if (axis == 0) {
              next_x[clips] = cutoff
              next_y[clips] = other
            } else {
              next_x[clips] = other
              next_y[clips] = cutoff
            }
            clips = clips + 1
          }
          if (high >= 0) {
            next_x[clips] = x_points[i]
            next_y[clips] = y_points[i]
            clips = clips + 1
          }
          i = i + 1
        }
        i = 0
        while (i < clips) {
          x_points[i] = next_x[i]
          y_points[i] = next_y[i]
          i = i + 1
        }
        count = clips
        boundary = boundary + 1
      }
      let mut signed_area = 0
      i = 0
      while (i < count) {
        let next_point = (i + 1) % count
        signed_area = signed_area + x_points[i] * y_points[next_point] - x_points[next_point] * y_points[i]
        i = i + 1
      }
      if (signed_area < 0) {
        signed_area = 0 - signed_area
      }
      digest = mix(digest, count)
      digest = mix(digest, signed_area)
      triangle = triangle + 1
    }
    tile = tile + 1
  }
  return digest
}
