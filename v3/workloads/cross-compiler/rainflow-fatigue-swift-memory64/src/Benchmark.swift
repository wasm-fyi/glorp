private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Extracts reversals from noisy strain gauge traces and applies four-point rainflow fatigue counting.
private var extrema = InlineArray<3072, Int32>(repeating: 0)
private var cycle_histogram = InlineArray<144, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var sensor: Int32 = 0
  while (sensor < 32) {
    var bucket: Int32 = 0
    while (bucket < 144) {
      cycle_histogram[Int(bucket)] = 0
      bucket = bucket + 1
    }
    var count: Int32 = 0
    var direction: Int32 = 0
    var prev: Int32 = 0
    var sample: Int32 = 0
    while (sample < 3072) {
      var phase: Int32 = (sample * (3 + sensor % 5)) % 190
      if (phase > 95) {
        phase = 190 - phase
      }
      var reading: Int32 = 768 + phase * (5 + (sample / 317) % 5) + (sample * 19 + sensor * 71) % 143
      var following: Int32 = 0
      if (reading > prev) {
        following = 1
      } else if (reading < prev) {
        following = 2
      }
      var reversal: Int32 = 0
      if (sample == 0) {
        reversal = 1
        following = 0
        prev = reading
      } else if (direction != 0 && following != 0 && direction != following) {
        reversal = 1
      }
      if (reversal > 0) {
        extrema[Int(count)] = prev
        count = count + 1
        var more: Int32 = 1
        while (count >= 4 && more > 0) {
          var left: Int32 = extrema[Int(count - 3)] - extrema[Int(count - 4)]
          var middle: Int32 = extrema[Int(count - 2)] - extrema[Int(count - 3)]
          var right: Int32 = extrema[Int(count - 1)] - extrema[Int(count - 2)]
          if (left < 0) {
            left = 0 - left
          }
          if (middle < 0) {
            middle = 0 - middle
          }
          if (right < 0) {
            right = 0 - right
          }
          if (middle <= left && middle <= right) {
            bucket = middle / 8
            cycle_histogram[Int(bucket)] = cycle_histogram[Int(bucket)] + 2
            extrema[Int(count - 3)] = extrema[Int(count - 1)]
            count = count - 2
          } else {
            more = 0
          }
        }
      }
      if (following > 0) {
        direction = following
      }
      prev = reading
      sample = sample + 1
    }
    if (prev != extrema[Int(count - 1)]) {
      extrema[Int(count)] = prev
      count = count + 1
    }
    var i: Int32 = 1
    while (i < count) {
      var partial: Int32 = extrema[Int(i)] - extrema[Int(i - 1)]
      if (partial < 0) {
        partial = 0 - partial
      }
      bucket = partial / 8
      cycle_histogram[Int(bucket)] = cycle_histogram[Int(bucket)] + 1
      i = i + 1
    }
    bucket = 0
    while (bucket < 144) {
      digest = mix(digest, cycle_histogram[Int(bucket)])
      bucket = bucket + 1
    }
    sensor = sensor + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
