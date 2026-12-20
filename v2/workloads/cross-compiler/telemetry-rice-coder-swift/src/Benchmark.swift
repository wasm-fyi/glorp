@_extern(c, "write_prefix_zeros")
private func writePrefixZeros(_ output: UnsafeMutableRawPointer, _ count: Int)

private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Compresses bounded sensor residuals with block-adaptive Rice coding and verifies decoded samples.
private var readings = InlineArray<1536, Int>(repeating: 0)
private var residuals = InlineArray<1536, Int>(repeating: 0)
private var packet = InlineArray<32768, Int>(repeating: 0)
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var record_id = 0
  while (record_id < 24) {
    var offset = 0
    var previous = 1024
    var i = 0
    while (i < 1536) {
      var sample = 960 + (i / 48) * 7 + (i % 48) * (1 + (record_id + i / 193) % 5)
      sample = sample + (i * 11 + record_id * 31) % (3 + (i / 128) % 17)
      var delta = sample - previous
      var code = 2 * delta
      if (delta < 0) {
        code = 0 - 2 * delta - 1
      }
      readings[i] = sample
      residuals[i] = code
      previous = sample
      i = i + 1
    }
    var base = 0
    while (base < 1536) {
      var sum = 0
      i = base
      while (i < base + 48) {
        sum = sum + residuals[i]
        i = i + 1
      }
      var divisor = 1
      while (divisor * 96 < sum) {
        divisor = divisor * 2
      }
      packet[offset] = divisor
      offset = offset + 1
      i = base
      while (i < base + 48) {
        var code = residuals[i]
        let prefix = code / divisor
        precondition(prefix >= 0 && offset + prefix < 32768)
        if prefix > 0 {
          withUnsafeMutablePointer(to: &packet) { buffer in
            let first = offset * MemoryLayout<Int>.stride
            writePrefixZeros(UnsafeMutableRawPointer(buffer).advanced(by: first), prefix)
          }
          offset += prefix
        }
        packet[offset] = 1
        offset = offset + 1
        var remain = code % divisor
        var weight = 1
        while (weight < divisor) {
          packet[offset] = (remain / weight) % 2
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
      var divisor = packet[offset]
      offset = offset + 1
      i = base
      while (i < base + 48) {
        var code = 0
        while (packet[offset] == 0) {
          code = code + divisor
          offset = offset + 1
        }
        offset = offset + 1
        var weight = 1
        while (weight < divisor) {
          code = code + weight * packet[offset]
          offset = offset + 1
          weight = weight * 2
        }
        var delta = code / 2
        if (code % 2 > 0) {
          delta = 0 - delta - 1
        }
        previous = previous + delta
        digest = mix(digest, previous + readings[i])
        i = i + 1
      }
      base = base + 48
    }
    record_id = record_id + 1
  }
  return digest
}
