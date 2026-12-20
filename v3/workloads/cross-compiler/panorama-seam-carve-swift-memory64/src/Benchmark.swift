private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Removes six minimum-energy vertical seams from each of eight grayscale panoramas.
private var pixels = InlineArray<5120, Int32>(repeating: 0)
private var costs = InlineArray<5120, Int32>(repeating: 0)
private var parents = InlineArray<5120, Int32>(repeating: 0)
private var seam = InlineArray<64, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var frame: Int32 = 0
  while (frame < 8) {
    var y: Int32 = 0
    while (y < 64) {
      var x: Int32 = 0
      while (x < 80) {
        pixels[Int(y * 80 + x)] = (x * x + y * 31 + x * y * 3 + (x / 11) * (y / 9) * 17 + frame * (101 + x)) % 256
        x = x + 1
      }
      y = y + 1
    }
    var width: Int32 = 80
    while (width > 74) {
      y = 0
      while (y < 64) {
        var x: Int32 = 0
        while (x < width) {
          var p: Int32 = y * 80 + x
          var l: Int32 = p
          var r: Int32 = p
          var u: Int32 = p
          var d: Int32 = p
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
          var gx: Int32 = pixels[Int(r)] - pixels[Int(l)]
          var gy: Int32 = pixels[Int(d)] - pixels[Int(u)]
          var energy: Int32 = gx * gx + gy * gy
          var parent: Int32 = x
          if (y > 0) {
            if (x > 0) {
              parent = x - 1
            }
            if (costs[Int(u)] < costs[Int(y * 80 - 80 + parent)]) {
              parent = x
            }
            if (x + 1 < width) {
              if (costs[Int(u + 1)] < costs[Int(y * 80 - 80 + parent)]) {
                parent = x + 1
              }
            }
            energy = energy + costs[Int(y * 80 - 80 + parent)]
          }
          costs[Int(p)] = energy
          parents[Int(p)] = parent
          x = x + 1
        }
        y = y + 1
      }
      var best: Int32 = 0
      var candidate: Int32 = 1
      while (candidate < width) {
        if (costs[Int(5040 + candidate)] < costs[Int(5040 + best)]) {
          best = candidate
        }
        candidate = candidate + 1
      }
      digest = mix(digest, costs[Int(5040 + best)] % 16777213)
      y = 64
      while (y > 0) {
        y = y - 1
        seam[Int(y)] = best
        best = parents[Int(y * 80 + best)]
      }
      y = 0
      while (y < 64) {
        var x: Int32 = seam[Int(y)]
        digest = mix(digest, x)
        while (x + 1 < width) {
          pixels[Int(y * 80 + x)] = pixels[Int(y * 80 + x + 1)]
          x = x + 1
        }
        y = y + 1
      }
      width = width - 1
    }
    y = 0
    while (y < 64) {
      var x: Int32 = 0
      while (x < width) {
        digest = mix(digest, pixels[Int(y * 80 + x)])
        x = x + 1
      }
      y = y + 1
    }
    frame = frame + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
