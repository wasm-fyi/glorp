// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Binarizes unevenly illuminated document scans using integral sums, local variances and row run lengths.
///|
pub fn benchmark() -> Int {
  let summed : FixedArray[Int] = FixedArray::make(6305, 0)
  let squared : FixedArray[Int] = FixedArray::make(6305, 0)
  let sampled : FixedArray[Int] = FixedArray::make(6144, 0)
  let mut digest = 17
  let mut scan_id = 0
  while (scan_id < 32) {
    let mut x = 0
    while (x < 97) {
      summed[x] = 0
      squared[x] = 0
      x = x + 1
    }
    let mut y = 0
    while (y < 64) {
      let mut row_sum = 0
      let mut row_square = 0
      summed[(y + 1) * 97] = 0
      squared[(y + 1) * 97] = 0
      x = 0
      while (x < 96) {
        let mut pixel = 126 + (x * 13 + 19 * (y / 11) + 7 * scan_id) % 113
        if ((x + y * 7 + (scan_id / 2) * 13) % 31 < 8) {
          pixel = pixel / 3 + (x * y) % 19
        }
        sampled[y * 96 + x] = pixel
        row_sum = row_sum + pixel
        row_square = row_square + pixel * pixel
        summed[(y + 1) * 97 + x + 1] = row_sum + summed[y * 97 + x + 1]
        squared[(y + 1) * 97 + x + 1] = row_square + squared[y * 97 + x + 1]
        x = x + 1
      }
      y = y + 1
    }
    y = 0
    while (y < 64) {
      x = 0
      let mut run = 0
      while (x < 96) {
        let mut left = 0
        let mut right = 96
        let mut top = 0
        let mut bottom = 64
        if (x >= 5) {
          left = x - 5
        }
        if (x < 90) {
          right = x + 6
        }
        if (y >= 4) {
          top = y - 4
        }
        if (y < 59) {
          bottom = y + 5
        }
        let area = (right - left) * (bottom - top)
        let ul = top * 97 + left
        let ur = top * 97 + right
        let ll = bottom * 97 + left
        let lr = bottom * 97 + right
        let local_sum = summed[lr] + summed[ul] - summed[ur] - summed[ll]
        let local_square = squared[lr] + squared[ul] - squared[ur] - squared[ll]
        let avg = local_sum / area
        let spread = local_square / area - avg * avg
        let mut cut = avg - 9
        if (spread > 2600) {
          cut = avg - 18
        }
        if (sampled[y * 96 + x] < cut) {
          run = run + 1
        } else if (run > 0) {
          digest = mix(digest, (x - run) * 128 + run)
          run = 0
        }
        x = x + 1
      }
      if (run > 0) {
        digest = mix(digest, (96 - run) * 128 + run)
      }
      digest = mix(digest, 16384 + y)
      y = y + 1
    }
    scan_id = scan_id + 1
  }
  return digest
}
