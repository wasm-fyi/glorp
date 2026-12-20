private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Runs a quantized vision layer with grouped convolution, bias, activation and spatial max pooling.
private var pixels = InlineArray<1728, Int32>(repeating: 0)
private var weights = InlineArray<162, Int32>(repeating: 0)
private var features = InlineArray<2904, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var image_id: Int32 = 0
  while (image_id < 24) {
    var pos: Int32 = 0
    while (pos < 1728) {
      var channel: Int32 = pos % 3
      var x: Int32 = (pos / 3) % 24
      var y: Int32 = pos / 72
      pixels[Int(pos)] = (x * 71 + y * 43 + (x / 7) * (y / 5) * 11 + image_id * 37 + channel * 53) % 127 - 63
      pos = pos + 1
    }
    pos = 0
    while (pos < 162) {
      weights[Int(pos)] = (pos * 19 + image_id * 3 + (pos / 17) * 7) % 17 - 8
      pos = pos + 1
    }
    var y: Int32 = 0
    while (y < 22) {
      var x: Int32 = 0
      while (x < 22) {
        var output_channel: Int32 = 0
        while (output_channel < 6) {
          var sum: Int32 = (output_channel * 71 + image_id * 31) % 256 - 128
          var channel: Int32 = 0
          while (channel < 3) {
            if (channel % 2 == output_channel % 2) {
              var index: Int32 = 0
              while (index < 9) {
                var source_pos: Int32 = (y + index / 3) * 72 + (x + index % 3) * 3 + channel
                var filter_pos: Int32 = output_channel * 27 + channel * 9 + index
                sum = sum + pixels[Int(source_pos)] * weights[Int(filter_pos)]
                index = index + 1
              }
            }
            channel = channel + 1
          }
          sum = sum / 16
          if (sum < 0) {
            sum = 0
          }
          if (sum > 255) {
            sum = 255
          }
          features[Int((y * 22 + x) * 6 + output_channel)] = sum
          output_channel = output_channel + 1
        }
        x = x + 1
      }
      y = y + 1
    }
    y = 0
    while (y < 22) {
      var x: Int32 = 0
      while (x < 22) {
        var channel: Int32 = 0
        while (channel < 6) {
          var p: Int32 = (y * 22 + x) * 6 + channel
          var value: Int32 = features[Int(p)]
          if (features[Int(p + 6)] > value) {
            value = features[Int(p + 6)]
          }
          if (features[Int(p + 132)] > value) {
            value = features[Int(p + 132)]
          }
          if (features[Int(p + 138)] > value) {
            value = features[Int(p + 138)]
          }
          digest = mix(digest, value)
          channel = channel + 1
        }
        x = x + 2
      }
      y = y + 2
    }
    image_id = image_id + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
