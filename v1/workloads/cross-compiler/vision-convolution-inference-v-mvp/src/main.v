module main

__global (
    pixels []int
    weights []int
    features []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Runs a quantized vision layer with grouped convolution, bias, activation and spatial max pooling.
@[export: 'benchmark']
fn benchmark() int {
    if pixels.len == 0 {
        pixels = []int{len: 1728, init: 0}
    }
    if weights.len == 0 {
        weights = []int{len: 162, init: 0}
    }
    if features.len == 0 {
        features = []int{len: 2904, init: 0}
    }
  mut digest := 17
  mut image_id := 0
  for image_id < 24 {
    mut pos := 0
    for pos < 1728 {
      mut channel := pos % 3
      mut x := (pos / 3) % 24
      mut y := pos / 72
      pixels[pos] = (x * 71 + y * 43 + (x / 7) * (y / 5) * 11 + image_id * 37 + channel * 53) % 127 - 63
      pos = pos + 1
    }
    pos = 0
    for pos < 162 {
      weights[pos] = (pos * 19 + image_id * 3 + (pos / 17) * 7) % 17 - 8
      pos = pos + 1
    }
    mut y := 0
    for y < 22 {
      mut x := 0
      for x < 22 {
        mut output_channel := 0
        for output_channel < 6 {
          mut sum := (output_channel * 71 + image_id * 31) % 256 - 128
          mut channel := 0
          for channel < 3 {
            if channel % 2 == output_channel % 2 {
              mut index := 0
              for index < 9 {
                mut source_pos := (y + index / 3) * 72 + (x + index % 3) * 3 + channel
                mut filter_pos := output_channel * 27 + channel * 9 + index
                sum = sum + pixels[source_pos] * weights[filter_pos]
                index = index + 1
              }
            }
            channel = channel + 1
          }
          sum = sum / 16
          if sum < 0 {
            sum = 0
          }
          if sum > 255 {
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
    for y < 22 {
      mut x := 0
      for x < 22 {
        mut channel := 0
        for channel < 6 {
          mut p := (y * 22 + x) * 6 + channel
          mut value := features[p]
          if features[p + 6] > value {
            value = features[p + 6]
          }
          if features[p + 132] > value {
            value = features[p + 132]
          }
          if features[p + 138] > value {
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
