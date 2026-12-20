private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Repairs short sensor impulses using two-level rolling histograms and median-centered deviation thresholds.
private var window = InlineArray<128, Int32>(repeating: 0)
private var histogram = InlineArray<256, Int32>(repeating: 0)
private var buckets = InlineArray<16, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var channel: Int32 = 0
  while (channel < 28) {
    var value: Int32 = 0
    while (value < 256) {
      histogram[Int(value)] = 0
      value = value + 1
    }
    var group: Int32 = 0
    while (group < 16) {
      buckets[Int(group)] = 0
      group = group + 1
    }
    var sample: Int32 = 0
    var corrected: Int32 = 0
    while (sample < 4096) {
      var center: Int32 = 80 + ((sample / 17) * 19 + channel * 17) % 95
      var reading: Int32 = center + (sample * 97 + channel * 73) % 37 - 18
      if ((sample * 53 + channel * 47 + (sample / 13) * 19) % 83 < 6) {
        reading = (sample * 97 + channel * 19) % 256
      }
      var cursor: Int32 = sample % 128
      var count: Int32 = sample + 1
      if (sample >= 128) {
        var dropped: Int32 = window[Int(cursor)]
        histogram[Int(dropped)] = histogram[Int(dropped)] - 1
        group = dropped / 16
        buckets[Int(group)] = buckets[Int(group)] - 1
        count = 128
      }
      window[Int(cursor)] = reading
      histogram[Int(reading)] = histogram[Int(reading)] + 1
      group = reading / 16
      buckets[Int(group)] = buckets[Int(group)] + 1
      var rank: Int32 = (count + 1) / 2
      group = 0
      while (rank > buckets[Int(group)]) {
        rank = rank - buckets[Int(group)]
        group = group + 1
      }
      var median: Int32 = 16 * group
      while (rank > histogram[Int(median)]) {
        rank = rank - histogram[Int(median)]
        median = median + 1
      }
      var diff: Int32 = reading - median
      if (diff < 0) {
        diff = 0 - diff
      }
      if (diff > 43 + channel % 11) {
        corrected = corrected + 1
        reading = median
      }
      digest = mix(digest, reading)
      sample = sample + 1
    }
    digest = mix(digest, corrected)
    channel = channel + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
