{.push checks: off.}

var pixels: array[1728, int32]
var weights: array[162, int32]
var features: array[2904, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Runs a quantized vision layer with grouped convolution, bias, activation and spatial max pooling.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var image_id: int32 = 0
  while (image_id < 24):
    var pos: int32 = 0
    while (pos < 1728):
      var channel: int32 = pos mod 3
      var x: int32 = (pos div 3) mod 24
      var y: int32 = pos div 72
      pixels[pos] = (x * 71 + y * 43 + (x div 7) * (y div 5) * 11 + image_id * 37 + channel * 53) mod 127 - 63
      pos = pos + 1
    pos = 0
    while (pos < 162):
      weights[pos] = (pos * 19 + image_id * 3 + (pos div 17) * 7) mod 17 - 8
      pos = pos + 1
    var y: int32 = 0
    while (y < 22):
      var x: int32 = 0
      while (x < 22):
        var output_channel: int32 = 0
        while (output_channel < 6):
          var sum: int32 = (output_channel * 71 + image_id * 31) mod 256 - 128
          var channel: int32 = 0
          while (channel < 3):
            if (channel mod 2 == output_channel mod 2):
              var index: int32 = 0
              while (index < 9):
                var source_pos: int32 = (y + index div 3) * 72 + (x + index mod 3) * 3 + channel
                var filter_pos: int32 = output_channel * 27 + channel * 9 + index
                sum = sum + pixels[source_pos] * weights[filter_pos]
                index = index + 1
            channel = channel + 1
          sum = sum div 16
          if (sum < 0):
            sum = 0
          if (sum > 255):
            sum = 255
          features[(y * 22 + x) * 6 + output_channel] = sum
          output_channel = output_channel + 1
        x = x + 1
      y = y + 1
    y = 0
    while (y < 22):
      var x: int32 = 0
      while (x < 22):
        var channel: int32 = 0
        while (channel < 6):
          var p: int32 = (y * 22 + x) * 6 + channel
          var value: int32 = features[p]
          if (features[p + 6] > value):
            value = features[p + 6]
          if (features[p + 132] > value):
            value = features[p + 132]
          if (features[p + 138] > value):
            value = features[p + 138]
          digest = mix(digest, value)
          channel = channel + 1
        x = x + 2
      y = y + 2
    image_id = image_id + 1
  return digest
