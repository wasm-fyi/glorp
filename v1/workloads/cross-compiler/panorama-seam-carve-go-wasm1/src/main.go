package main

var pixels [5120]int32
var costs [5120]int32
var parents [5120]int32
var seam [64]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Removes six minimum-energy vertical seams from each of eight grayscale panoramas.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var frame int32 = 0
  for (frame < 8) {
    var y int32 = 0
    for (y < 64) {
      var x int32 = 0
      for (x < 80) {
        pixels[y * 80 + x] = (x * x + y * 31 + x * y * 3 + (x / 11) * (y / 9) * 17 + frame * (101 + x)) % 256
        x = x + 1
      }
      y = y + 1
    }
    var width int32 = 80
    for (width > 74) {
      y = 0
      for (y < 64) {
        var x int32 = 0
        for (x < width) {
          var p int32 = y * 80 + x
          var l int32 = p
          var r int32 = p
          var u int32 = p
          var d int32 = p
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
          var gx int32 = pixels[r] - pixels[l]
          var gy int32 = pixels[d] - pixels[u]
          var energy int32 = gx * gx + gy * gy
          var parent int32 = x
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
      var best int32 = 0
      var candidate int32 = 1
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
        var x int32 = seam[y]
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
      var x int32 = 0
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

func main() {}
