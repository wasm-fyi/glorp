private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Sobel gradients, non-maximum suppression and orientation histograms.
private var pixels = InlineArray<12288, Int32>(repeating: 0)
private var gradient = InlineArray<12288, Int32>(repeating: 0)
private var orientation = InlineArray<12288, Int32>(repeating: 0)
private var histogram = InlineArray<192, Int32>(repeating: 0)
private func absolute(_ x: Int32) -> Int32 {
  if (x < 0) {
    return -x
  }
  return x
}
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var frame: Int32 = 0
  while (frame < 14) {
    var i: Int32 = 0
    while (i < 12288) {
      var x: Int32 = i % 128
      var y: Int32 = i / 128
      pixels[Int(i)] = (x * x + y * 9 + frame * 21 + (x / 23) * (y / 14) * 71) % 256
      gradient[Int(i)] = 0
      i = i + 1
    }
    i = 0
    while (i < 192) {
      histogram[Int(i)] = 0
      i = i + 1
    }
    var y: Int32 = 1
    while (y < 95) {
      var x: Int32 = 1
      while (x < 127) {
        var p: Int32 = y * 128 + x
        var a: Int32 = pixels[Int(p - 129)]
        var b: Int32 = pixels[Int(p - 128)]
        var c: Int32 = pixels[Int(p - 127)]
        var d: Int32 = pixels[Int(p - 1)]
        var f: Int32 = pixels[Int(p + 1)]
        var g: Int32 = pixels[Int(p + 127)]
        var h: Int32 = pixels[Int(p + 128)]
        var j: Int32 = pixels[Int(p + 129)]
        var gx: Int32 = c + 2 * f + j - a - 2 * d - g
        var gy: Int32 = g + 2 * h + j - a - 2 * b - c
        var ax: Int32 = absolute(gx)
        var ay: Int32 = absolute(gy)
        var dir: Int32 = 0
        if (ay * 2 < ax) {
          dir = 0
        } else if (ax * 2 < ay) {
          dir = 1
        } else if (gx * gy >= 0) {
          dir = 2
        } else {
          dir = 3
        }
        orientation[Int(p)] = dir
        gradient[Int(p)] = ax + ay
        x = x + 1
      }
      y = y + 1
    }
    y = 1
    while (y < 95) {
      var x: Int32 = 1
      while (x < 127) {
        var p: Int32 = y * 128 + x
        var dir: Int32 = orientation[Int(p)]
        var offset: Int32 = 1
        if (dir == 1) {
          offset = 128
        } else if (dir == 2) {
          offset = 129
        } else if (dir == 3) {
          offset = 127
        }
        var weight: Int32 = gradient[Int(p)]
        if (weight > gradient[Int(p - offset)] && weight >= gradient[Int(p + offset)]) {
          var bin: Int32 = ((y / 16) * 8 + x / 16) * 4 + dir
          histogram[Int(bin)] = histogram[Int(bin)] + weight
        }
        x = x + 1
      }
      y = y + 1
    }
    i = 0
    while (i < 192) {
      digest = mix(digest, histogram[Int(i)])
      i = i + 1
    }
    frame = frame + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
