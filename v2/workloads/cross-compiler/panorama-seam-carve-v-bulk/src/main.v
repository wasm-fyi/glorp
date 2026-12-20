module main

__global (
    pixels []int
    costs []int
    parents []int
    seam []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Removes six minimum-energy vertical seams from each of eight grayscale panoramas.
@[export: 'benchmark']
fn benchmark() int {
    if pixels.len == 0 {
        pixels = []int{len: 5120, init: 0}
    }
    if costs.len == 0 {
        costs = []int{len: 5120, init: 0}
    }
    if parents.len == 0 {
        parents = []int{len: 5120, init: 0}
    }
    if seam.len == 0 {
        seam = []int{len: 64, init: 0}
    }
  mut digest := 17
  mut frame := 0
  for frame < 8 {
    mut y := 0
    for y < 64 {
      mut x := 0
      for x < 80 {
        pixels[y * 80 + x] = (x * x + y * 31 + x * y * 3 + (x / 11) * (y / 9) * 17 + frame * (101 + x)) % 256
        x = x + 1
      }
      y = y + 1
    }
    mut width := 80
    for width > 74 {
      y = 0
      for y < 64 {
        mut x := 0
        for x < width {
          mut p := y * 80 + x
          mut l := p
          mut r := p
          mut u := p
          mut d := p
          if x > 0 {
            l = p - 1
          }
          if x + 1 < width {
            r = p + 1
          }
          if y > 0 {
            u = p - 80
          }
          if y < 63 {
            d = p + 80
          }
          mut gx := pixels[r] - pixels[l]
          mut gy := pixels[d] - pixels[u]
          mut energy := gx * gx + gy * gy
          mut parent := x
          if y > 0 {
            if x > 0 {
              parent = x - 1
            }
            if costs[u] < costs[y * 80 - 80 + parent] {
              parent = x
            }
            if x + 1 < width {
              if costs[u + 1] < costs[y * 80 - 80 + parent] {
                parent = x + 1
              }
            }
            energy = energy + costs[y * 80 - 80 + parent]
          }
          costs[p] = energy
          parents[p] = parent
          x = x + 1
        }
        y = y + 1
      }
      mut best := 0
      mut candidate := 1
      for candidate < width {
        if costs[5040 + candidate] < costs[5040 + best] {
          best = candidate
        }
        candidate = candidate + 1
      }
      digest = mix(digest, costs[5040 + best] % 16777213)
      y = 64
      for y > 0 {
        y = y - 1
        seam[y] = best
        best = parents[y * 80 + best]
      }
      y = 0
      for y < 64 {
        mut x := seam[y]
        digest = mix(digest, x)
        for x + 1 < width {
          pixels[y * 80 + x] = pixels[y * 80 + x + 1]
          x = x + 1
        }
        y = y + 1
      }
      width = width - 1
    }
    y = 0
    for y < 64 {
      mut x := 0
      for x < width {
        digest = mix(digest, pixels[y * 80 + x])
        x = x + 1
      }
      y = y + 1
    }
    frame = frame + 1
  }
  return digest
}
