private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Decodes multiplexed instrument channels and ranks dominant Walsh coefficients over synchronized sample blocks.
private var sample_block = InlineArray<256, Int32>(repeating: 0)
private var power = InlineArray<256, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var instrument: Int32 = 0
  while (instrument < 32) {
    var bin: Int32 = 0
    while (bin < 256) {
      power[Int(bin)] = 0
      bin = bin + 1
    }
    var frame: Int32 = 0
    while (frame < 24) {
      var sample: Int32 = 0
      while (sample < 256) {
        var carriers: Int32 = 0
        var lane: Int32 = 1
        while (lane <= 8) {
          var speaker: Int32 = (instrument * 37 + frame * 11 + lane * 53) % 256
          var code_sign: Int32 = 1
          var address: Int32 = sample
          while (address > 0 && speaker > 0) {
            if (address % 2 == 1 && speaker % 2 == 1) {
              code_sign = 0 - code_sign
            }
            address = address / 2
            speaker = speaker / 2
          }
          carriers = carriers + code_sign * (13 + lane * lane + frame % 7)
          lane = lane + 1
        }
        sample_block[Int(sample)] = carriers + (sample * 31 + instrument * 13 + frame * 17) % 61 - 30
        sample = sample + 1
      }
      var value_stride: Int32 = 1
      while (value_stride < 256) {
        var group: Int32 = 0
        while (group < 256) {
          var item: Int32 = 0
          while (item < value_stride) {
            var left: Int32 = group + item
            var right: Int32 = left + value_stride
            var a: Int32 = sample_block[Int(left)]
            var b: Int32 = sample_block[Int(right)]
            sample_block[Int(left)] = a + b
            sample_block[Int(right)] = a - b
            item = item + 1
          }
          group = group + value_stride * 2
        }
        value_stride = value_stride * 2
      }
      bin = 0
      while (bin < 256) {
        var coefficient: Int32 = sample_block[Int(bin)]
        if (coefficient < 0) {
          coefficient = 0 - coefficient
        }
        power[Int(bin)] = power[Int(bin)] + coefficient
        bin = bin + 1
      }
      frame = frame + 1
    }
    var place: Int32 = 0
    while (place < 12) {
      var best: Int32 = 0
      bin = 1
      while (bin < 256) {
        if (power[Int(bin)] > power[Int(best)]) {
          best = bin
        }
        bin = bin + 1
      }
      digest = mix(digest, best)
      digest = mix(digest, power[Int(best)])
      power[Int(best)] = 0
      place = place + 1
    }
    instrument = instrument + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
