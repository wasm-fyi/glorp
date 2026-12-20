private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Computes directional terrain shadows and direct solar exposure from integer horizon envelopes.
private var ground = InlineArray<3072, Int32>(repeating: 0)
private var exposed = InlineArray<3072, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var latitude: Int32 = 0
  while (latitude < 24) {
    var pos: Int32 = 0
    while (pos < 3072) {
      var x: Int32 = pos % 64
      var y: Int32 = pos / 64
      ground[Int(pos)] = 45 + ((x / 5) * (y / 7) * 19 + latitude * 53) % 173 + (x * 31 + y * 13 + latitude * 37) % 57
      exposed[Int(pos)] = 0
      pos = pos + 1
    }
    var direction: Int32 = 0
    while (direction < 4) {
      var slope: Int32 = 3 + (direction * 13 + latitude * 19) % 27
      var lines: Int32 = 48
      var steps: Int32 = 64
      if (direction > 1) {
        lines = 64
        steps = 48
      }
      var line_id: Int32 = 0
      while (line_id < lines) {
        var step_id: Int32 = 0
        var skyline: Int32 = 0
        while (step_id < steps) {
          pos = line_id * 64 + step_id
          if (direction == 1) {
            pos = line_id * 64 + 63 - step_id
          } else if (direction == 2) {
            pos = 64 * step_id + line_id
          } else if (direction == 3) {
            pos = 64 * (47 - step_id) + line_id
          }
          var projection: Int32 = ground[Int(pos)] * 16 + slope * step_id
          if (projection >= skyline) {
            exposed[Int(pos)] = exposed[Int(pos)] + 20 + slope
            skyline = projection
          }
          step_id = step_id + 1
        }
        line_id = line_id + 1
      }
      direction = direction + 1
    }
    pos = 0
    while (pos < 3072) {
      digest = mix(digest, exposed[Int(pos)])
      pos = pos + 1
    }
    latitude = latitude + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
