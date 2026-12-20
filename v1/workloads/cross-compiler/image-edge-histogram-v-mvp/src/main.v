module main

__global (
    pixels []int
    gradient []int
    orientation []int
    histogram []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Sobel gradients, non-maximum suppression and orientation histograms.
fn absolute(x int) int {
  if x < 0 {
    return -x
  }
  return x
}
@[export: 'benchmark']
fn benchmark() int {
    if pixels.len == 0 {
        pixels = []int{len: 12288, init: 0}
    }
    if gradient.len == 0 {
        gradient = []int{len: 12288, init: 0}
    }
    if orientation.len == 0 {
        orientation = []int{len: 12288, init: 0}
    }
    if histogram.len == 0 {
        histogram = []int{len: 192, init: 0}
    }
  mut digest := 17
  mut frame := 0
  for frame < 14 {
    mut i := 0
    for i < 12288 {
      mut x := i % 128
      mut y := i / 128
      pixels[i] = (x * x + y * 9 + frame * 21 + (x / 23) * (y / 14) * 71) % 256
      gradient[i] = 0
      i = i + 1
    }
    i = 0
    for i < 192 {
      histogram[i] = 0
      i = i + 1
    }
    mut y := 1
    for y < 95 {
      mut x := 1
      for x < 127 {
        mut p := y * 128 + x
        mut a := pixels[p - 129]
        mut b := pixels[p - 128]
        mut c := pixels[p - 127]
        mut d := pixels[p - 1]
        mut f := pixels[p + 1]
        mut g := pixels[p + 127]
        mut h := pixels[p + 128]
        mut j := pixels[p + 129]
        mut gx := c + 2 * f + j - a - 2 * d - g
        mut gy := g + 2 * h + j - a - 2 * b - c
        mut ax := absolute(gx)
        mut ay := absolute(gy)
        mut dir := 0
        if ay * 2 < ax {
          dir = 0
        } else if ax * 2 < ay {
          dir = 1
        } else if gx * gy >= 0 {
          dir = 2
        } else {
          dir = 3
        }
        orientation[p] = dir
        gradient[p] = ax + ay
        x = x + 1
      }
      y = y + 1
    }
    y = 1
    for y < 95 {
      mut x := 1
      for x < 127 {
        mut p := y * 128 + x
        mut dir := orientation[p]
        mut offset := 1
        if dir == 1 {
          offset = 128
        } else if dir == 2 {
          offset = 129
        } else if dir == 3 {
          offset = 127
        }
        mut weight := gradient[p]
        if weight > gradient[p - offset] && weight >= gradient[p + offset] {
          mut bin := ((y / 16) * 8 + x / 16) * 4 + dir
          histogram[bin] = histogram[bin] + weight
        }
        x = x + 1
      }
      y = y + 1
    }
    i = 0
    for i < 192 {
      digest = mix(digest, histogram[i])
      i = i + 1
    }
    frame = frame + 1
  }
  return digest
}
