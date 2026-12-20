module main

__global (
    x_points []int
    y_points []int
    next_x []int
    next_y []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Clips survey mesh triangles to map tiles and accumulates conserved signed polygon area.
@[export: 'benchmark']
fn benchmark() int {
    if x_points.len == 0 {
        x_points = []int{len: 12, init: 0}
    }
    if y_points.len == 0 {
        y_points = []int{len: 12, init: 0}
    }
    if next_x.len == 0 {
        next_x = []int{len: 12, init: 0}
    }
    if next_y.len == 0 {
        next_y = []int{len: 12, init: 0}
    }
  mut digest := 17
  mut tile := 0
  for tile < 28 {
    mut triangle := 0
    for triangle < 576 {
      mut i := 0
      for i < 3 {
        x_points[i] = (triangle * 173 + (triangle / 17) * i * 31 + tile * 13 + i * 137) % 384
        y_points[i] = (triangle * 131 + (triangle / 19) * i * 17 + tile * 43 + i * 163) % 384
        i = i + 1
      }
      mut count := 3
      mut boundary := 0
      for boundary < 4 && count > 0 {
        mut clips := 0
        mut axis := boundary % 2
        mut cutoff := 64
        mut direction := 1
        if boundary > 1 {
          cutoff = 320
          direction = -1
        }
        i = 0
        for i < count {
          mut prior := (i + count - 1) % count
          mut a := x_points[prior]
          mut b := x_points[i]
          mut av := y_points[prior]
          mut bv := y_points[i]
          if axis == 1 {
            a = y_points[prior]
            b = y_points[i]
            av = x_points[prior]
            bv = x_points[i]
          }
          mut low := (a - cutoff) * direction
          mut high := (b - cutoff) * direction
          if (low < 0 && high >= 0) || (low >= 0 && high < 0) {
            mut other := av + (bv - av) * (cutoff - a) / (b - a)
            if axis == 0 {
              next_x[clips] = cutoff
              next_y[clips] = other
            } else {
              next_x[clips] = other
              next_y[clips] = cutoff
            }
            clips = clips + 1
          }
          if high >= 0 {
            next_x[clips] = x_points[i]
            next_y[clips] = y_points[i]
            clips = clips + 1
          }
          i = i + 1
        }
        i = 0
        for i < clips {
          x_points[i] = next_x[i]
          y_points[i] = next_y[i]
          i = i + 1
        }
        count = clips
        boundary = boundary + 1
      }
      mut signed_area := 0
      i = 0
      for i < count {
        mut next_point := (i + 1) % count
        signed_area = signed_area + x_points[i] * y_points[next_point] - x_points[next_point] * y_points[i]
        i = i + 1
      }
      if signed_area < 0 {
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
