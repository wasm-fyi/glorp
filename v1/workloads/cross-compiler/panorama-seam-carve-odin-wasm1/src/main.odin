package main

pixels: [5120]i32
costs: [5120]i32
parents: [5120]i32
seam: [64]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Removes six minimum-energy vertical seams from each of eight grayscale panoramas.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  frame: i32 = 0
  for (frame < 8) {
    y: i32 = 0
    for (y < 64) {
      x: i32 = 0
      for (x < 80) {
        pixels[y * 80 + x] = (x * x + y * 31 + x * y * 3 + (x / 11) * (y / 9) * 17 + frame * (101 + x)) % 256
        x = x + 1
      }
      y = y + 1
    }
    width: i32 = 80
    for (width > 74) {
      y = 0
      for (y < 64) {
        x: i32 = 0
        for (x < width) {
          p: i32 = y * 80 + x
          l: i32 = p
          r: i32 = p
          u: i32 = p
          d: i32 = p
          if (x > 0) {
            l = p - 1
          }
          if (x + 1 < width) {
            r = p + 1
          }
          if (y > 0) {
            u = p - 80
          }
          if (y < 63) {
            d = p + 80
          }
          gx: i32 = pixels[r] - pixels[l]
          gy: i32 = pixels[d] - pixels[u]
          energy: i32 = gx * gx + gy * gy
          parent: i32 = x
          if (y > 0) {
            if (x > 0) {
              parent = x - 1
            }
            if (costs[u] < costs[y * 80 - 80 + parent]) {
              parent = x
            }
            if (x + 1 < width) {
              if (costs[u + 1] < costs[y * 80 - 80 + parent]) {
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
      best: i32 = 0
      candidate: i32 = 1
      for (candidate < width) {
        if (costs[5040 + candidate] < costs[5040 + best]) {
          best = candidate
        }
        candidate = candidate + 1
      }
      digest = mix(digest, costs[5040 + best] % 16777213)
      y = 64
      for (y > 0) {
        y = y - 1
        seam[y] = best
        best = parents[y * 80 + best]
      }
      y = 0
      for (y < 64) {
        x: i32 = seam[y]
        digest = mix(digest, x)
        for (x + 1 < width) {
          pixels[y * 80 + x] = pixels[y * 80 + x + 1]
          x = x + 1
        }
        y = y + 1
      }
      width = width - 1
    }
    y = 0
    for (y < 64) {
      x: i32 = 0
      for (x < width) {
        digest = mix(digest, pixels[y * 80 + x])
        x = x + 1
      }
      y = y + 1
    }
    frame = frame + 1
  }
  return digest
}
