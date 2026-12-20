package main

pixels: [1728]i32
weights: [162]i32
features: [2904]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Runs a quantized vision layer with grouped convolution, bias, activation and spatial max pooling.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  image_id: i32 = 0
  for (image_id < 24) {
    pos: i32 = 0
    for (pos < 1728) {
      channel: i32 = pos % 3
      x: i32 = (pos / 3) % 24
      y: i32 = pos / 72
      pixels[pos] = (x * 71 + y * 43 + (x / 7) * (y / 5) * 11 + image_id * 37 + channel * 53) % 127 - 63
      pos = pos + 1
    }
    pos = 0
    for (pos < 162) {
      weights[pos] = (pos * 19 + image_id * 3 + (pos / 17) * 7) % 17 - 8
      pos = pos + 1
    }
    y: i32 = 0
    for (y < 22) {
      x: i32 = 0
      for (x < 22) {
        output_channel: i32 = 0
        for (output_channel < 6) {
          sum: i32 = (output_channel * 71 + image_id * 31) % 256 - 128
          channel: i32 = 0
          for (channel < 3) {
            if (channel % 2 == output_channel % 2) {
              index: i32 = 0
              for (index < 9) {
                source_pos: i32 = (y + index / 3) * 72 + (x + index % 3) * 3 + channel
                filter_pos: i32 = output_channel * 27 + channel * 9 + index
                sum = sum + pixels[source_pos] * weights[filter_pos]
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
          features[(y * 22 + x) * 6 + output_channel] = sum
          output_channel = output_channel + 1
        }
        x = x + 1
      }
      y = y + 1
    }
    y = 0
    for (y < 22) {
      x: i32 = 0
      for (x < 22) {
        channel: i32 = 0
        for (channel < 6) {
          p: i32 = (y * 22 + x) * 6 + channel
          value: i32 = features[p]
          if (features[p + 6] > value) {
            value = features[p + 6]
          }
          if (features[p + 132] > value) {
            value = features[p + 132]
          }
          if (features[p + 138] > value) {
            value = features[p + 138]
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
