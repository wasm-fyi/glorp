private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Compresses bounded sensor residuals with block-adaptive Rice coding and verifies decoded samples.
private var readings = InlineArray<1536, Int32>(repeating: 0)
private var residuals = InlineArray<1536, Int32>(repeating: 0)
private var packet = InlineArray<32768, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var record_id: Int32 = 0
  while (record_id < 24) {
    var offset: Int32 = 0
    var previous: Int32 = 1024
    var i: Int32 = 0
    while (i < 1536) {
      var sample: Int32 = 960 + (i / 48) * 7 + (i % 48) * (1 + (record_id + i / 193) % 5)
      sample = sample + (i * 11 + record_id * 31) % (3 + (i / 128) % 17)
      var delta: Int32 = sample - previous
      var code: Int32 = 2 * delta
      if (delta < 0) {
        code = 0 - 2 * delta - 1
      }
      readings[Int(i)] = sample
      residuals[Int(i)] = code
      previous = sample
      i = i + 1
    }
    var base: Int32 = 0
    while (base < 1536) {
      var sum: Int32 = 0
      i = base
      while (i < base + 48) {
        sum = sum + residuals[Int(i)]
        i = i + 1
      }
      var divisor: Int32 = 1
      while (divisor * 96 < sum) {
        divisor = divisor * 2
      }
      packet[Int(offset)] = divisor
      offset = offset + 1
      i = base
      while (i < base + 48) {
        var code: Int32 = residuals[Int(i)]
        var prefix: Int32 = code / divisor
        while (prefix > 0) {
          packet[Int(offset)] = 0
          offset = offset + 1
          prefix = prefix - 1
        }
        packet[Int(offset)] = 1
        offset = offset + 1
        var remain: Int32 = code % divisor
        var weight: Int32 = 1
        while (weight < divisor) {
          packet[Int(offset)] = (remain / weight) % 2
          offset = offset + 1
          weight = weight * 2
        }
        i = i + 1
      }
      base = base + 48
    }
    digest = mix(digest, offset)
    previous = 1024
    offset = 0
    base = 0
    while (base < 1536) {
      var divisor: Int32 = packet[Int(offset)]
      offset = offset + 1
      i = base
      while (i < base + 48) {
        var code: Int32 = 0
        while (packet[Int(offset)] == 0) {
          code = code + divisor
          offset = offset + 1
        }
        offset = offset + 1
        var weight: Int32 = 1
        while (weight < divisor) {
          code = code + weight * packet[Int(offset)]
          offset = offset + 1
          weight = weight * 2
        }
        var delta: Int32 = code / 2
        if (code % 2 > 0) {
          delta = 0 - delta - 1
        }
        previous = previous + delta
        digest = mix(digest, previous + readings[Int(i)])
        i = i + 1
      }
      base = base + 48
    }
    record_id = record_id + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
