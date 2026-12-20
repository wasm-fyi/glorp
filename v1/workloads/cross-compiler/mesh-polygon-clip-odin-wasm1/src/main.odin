package main

x_points: [12]i32
y_points: [12]i32
next_x: [12]i32
next_y: [12]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Clips survey mesh triangles to map tiles and accumulates conserved signed polygon area.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  tile: i32 = 0
  for (tile < 28) {
    triangle: i32 = 0
    for (triangle < 576) {
      i: i32 = 0
      for (i < 3) {
        x_points[i] = (triangle * 173 + (triangle / 17) * i * 31 + tile * 13 + i * 137) % 384
        y_points[i] = (triangle * 131 + (triangle / 19) * i * 17 + tile * 43 + i * 163) % 384
        i = i + 1
      }
      count: i32 = 3
      boundary: i32 = 0
      for (boundary < 4 && count > 0) {
        clips: i32 = 0
        axis: i32 = boundary % 2
        cutoff: i32 = 64
        direction: i32 = 1
        if (boundary > 1) {
          cutoff = 320
          direction = -1
        }
        i = 0
        for (i < count) {
          prior: i32 = (i + count - 1) % count
          a: i32 = x_points[prior]
          b: i32 = x_points[i]
          av: i32 = y_points[prior]
          bv: i32 = y_points[i]
          if (axis == 1) {
            a = y_points[prior]
            b = y_points[i]
            av = x_points[prior]
            bv = x_points[i]
          }
          low: i32 = (a - cutoff) * direction
          high: i32 = (b - cutoff) * direction
          if ((low < 0 && high >= 0) || (low >= 0 && high < 0)) {
            other: i32 = av + (bv - av) * (cutoff - a) / (b - a)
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
        for (i < clips) {
          x_points[i] = next_x[i]
          y_points[i] = next_y[i]
          i = i + 1
        }
        count = clips
        boundary = boundary + 1
      }
      signed_area: i32 = 0
      i = 0
      for (i < count) {
        next_point: i32 = (i + 1) % count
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
