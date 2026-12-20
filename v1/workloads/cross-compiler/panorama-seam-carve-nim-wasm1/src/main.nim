{.push checks: off.}

var pixels: array[5120, int32]
var costs: array[5120, int32]
var parents: array[5120, int32]
var seam: array[64, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Removes six minimum-energy vertical seams from each of eight grayscale panoramas.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var frame: int32 = 0
  while (frame < 8):
    var y: int32 = 0
    while (y < 64):
      var x: int32 = 0
      while (x < 80):
        pixels[y * 80 + x] = (x * x + y * 31 + x * y * 3 + (x div 11) * (y div 9) * 17 + frame * (101 + x)) mod 256
        x = x + 1
      y = y + 1
    var width: int32 = 80
    while (width > 74):
      y = 0
      while (y < 64):
        var x: int32 = 0
        while (x < width):
          var p: int32 = y * 80 + x
          var l: int32 = p
          var r: int32 = p
          var u: int32 = p
          var d: int32 = p
          if (x > 0):
            l = p - 1
          if (x + 1 < width):
            r = p + 1
          if (y > 0):
            u = p - 80
          if (y < 63):
            d = p + 80
          var gx: int32 = pixels[r] - pixels[l]
          var gy: int32 = pixels[d] - pixels[u]
          var energy: int32 = gx * gx + gy * gy
          var parent: int32 = x
          if (y > 0):
            if (x > 0):
              parent = x - 1
            if (costs[u] < costs[y * 80 - 80 + parent]):
              parent = x
            if (x + 1 < width):
              if (costs[u + 1] < costs[y * 80 - 80 + parent]):
                parent = x + 1
            energy = energy + costs[y * 80 - 80 + parent]
          costs[p] = energy
          parents[p] = parent
          x = x + 1
        y = y + 1
      var best: int32 = 0
      var candidate: int32 = 1
      while (candidate < width):
        if (costs[5040 + candidate] < costs[5040 + best]):
          best = candidate
        candidate = candidate + 1
      digest = mix(digest, costs[5040 + best] mod 16777213)
      y = 64
      while (y > 0):
        y = y - 1
        seam[y] = best
        best = parents[y * 80 + best]
      y = 0
      while (y < 64):
        var x: int32 = seam[y]
        digest = mix(digest, x)
        while (x + 1 < width):
          pixels[y * 80 + x] = pixels[y * 80 + x + 1]
          x = x + 1
        y = y + 1
      width = width - 1
    y = 0
    while (y < 64):
      var x: int32 = 0
      while (x < width):
        digest = mix(digest, pixels[y * 80 + x])
        x = x + 1
      y = y + 1
    frame = frame + 1
  return digest
