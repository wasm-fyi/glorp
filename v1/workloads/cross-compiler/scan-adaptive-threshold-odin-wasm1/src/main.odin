package main

summed: [6305]i32
squared: [6305]i32
sampled: [6144]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Binarizes unevenly illuminated document scans using integral sums, local variances and row run lengths.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  scan_id: i32 = 0
  for (scan_id < 32) {
    x: i32 = 0
    for (x < 97) {
      summed[x] = 0
      squared[x] = 0
      x = x + 1
    }
    y: i32 = 0
    for (y < 64) {
      row_sum: i32 = 0
      row_square: i32 = 0
      summed[(y + 1) * 97] = 0
      squared[(y + 1) * 97] = 0
      x = 0
      for (x < 96) {
        pixel: i32 = 126 + (x * 13 + 19 * (y / 11) + 7 * scan_id) % 113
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
    for (y < 64) {
      x = 0
      run: i32 = 0
      for (x < 96) {
        left: i32 = 0
        right: i32 = 96
        top: i32 = 0
        bottom: i32 = 64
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
        area: i32 = (right - left) * (bottom - top)
        ul: i32 = top * 97 + left
        ur: i32 = top * 97 + right
        ll: i32 = bottom * 97 + left
        lr: i32 = bottom * 97 + right
        local_sum: i32 = summed[lr] + summed[ul] - summed[ur] - summed[ll]
        local_square: i32 = squared[lr] + squared[ul] - squared[ur] - squared[ll]
        avg: i32 = local_sum / area
        spread: i32 = local_square / area - avg * avg
        cut: i32 = avg - 9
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
