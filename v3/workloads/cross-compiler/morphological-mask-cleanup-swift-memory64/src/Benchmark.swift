private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Removes speckle and bridges small gaps in binary coverage masks with alternating cross stencils.
private var coverage_mask = InlineArray<4096, Int32>(repeating: 0)
private var pending_mask = InlineArray<4096, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var frame: Int32 = 0
  while (frame < 25) {
    var pixel: Int32 = 0
    while (pixel < 4096) {
      var x: Int32 = pixel % 64
      var y: Int32 = pixel / 64
      var footprint: Int32 = ((x / 9) * (y / 7) + frame * (y / 11) + x * 3 + y * 5) % 47
      var assigned: Int32 = 0
      if (footprint < 18 || ((x + y + frame) % 16 < 10 && (x + 3 * y + frame) % 37 < 25)) {
        assigned = 1
      }
      if ((x * 13 + y * 19 + frame * 17) % 61 < 4) {
        assigned = 1 - assigned
      }
      coverage_mask[Int(pixel)] = assigned
      pixel = pixel + 1
    }
    var phase: Int32 = 0
    while (phase < 4) {
      pixel = 0
      while (pixel < 4096) {
        var count: Int32 = coverage_mask[Int(pixel)]
        if (pixel % 64 > 0) {
          count = count + coverage_mask[Int(pixel - 1)]
        }
        if (pixel % 64 < 63) {
          count = count + coverage_mask[Int(pixel + 1)]
        }
        if (pixel >= 64) {
          count = count + coverage_mask[Int(pixel - 64)]
        }
        if (pixel < 4032) {
          count = count + coverage_mask[Int(pixel + 64)]
        }
        var assigned: Int32 = 0
        if (phase == 0 || phase == 3) {
          if (count == 5) {
            assigned = 1
          }
        } else {
          if (count > 0) {
            assigned = 1
          }
        }
        pending_mask[Int(pixel)] = assigned
        pixel = pixel + 1
      }
      pixel = 0
      while (pixel < 4096) {
        coverage_mask[Int(pixel)] = pending_mask[Int(pixel)]
        pixel = pixel + 1
      }
      phase = phase + 1
    }
    var y: Int32 = 0
    while (y < 64) {
      var x: Int32 = 0
      var runs: Int32 = 0
      var prev: Int32 = 0
      var pixels: Int32 = 0
      while (x < 64) {
        var value: Int32 = coverage_mask[Int(y * 64 + x)]
        if (value > prev) {
          runs = runs + 1
        }
        pixels = pixels + value
        prev = value
        x = x + 1
      }
      digest = mix(digest, 65 * runs + pixels)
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
