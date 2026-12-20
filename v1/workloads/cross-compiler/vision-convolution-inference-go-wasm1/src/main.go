package main

var pixels [1728]int32
var weights [162]int32
var features [2904]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Runs a quantized vision layer with grouped convolution, bias, activation and spatial max pooling.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var image_id int32 = 0
  for (image_id < 24) {
    var pos int32 = 0
    for (pos < 1728) {
      var channel int32 = pos % 3
      var x int32 = (pos / 3) % 24
      var y int32 = pos / 72
      pixels[pos] = (x * 71 + y * 43 + (x / 7) * (y / 5) * 11 + image_id * 37 + channel * 53) % 127 - 63
      pos = pos + 1
    }
    pos = 0
    for (pos < 162) {
      weights[pos] = (pos * 19 + image_id * 3 + (pos / 17) * 7) % 17 - 8
      pos = pos + 1
    }
    var y int32 = 0
    for (y < 22) {
      var x int32 = 0
      for (x < 22) {
        var output_channel int32 = 0
        for (output_channel < 6) {
          var sum int32 = (output_channel * 71 + image_id * 31) % 256 - 128
          var channel int32 = 0
          for (channel < 3) {
            if (channel % 2 == output_channel % 2) {
              var index int32 = 0
              for (index < 9) {
                var source_pos int32 = (y + index / 3) * 72 + (x + index % 3) * 3 + channel
                var filter_pos int32 = output_channel * 27 + channel * 9 + index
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
      var x int32 = 0
      for (x < 22) {
        var channel int32 = 0
        for (channel < 6) {
          var p int32 = (y * 22 + x) * 6 + channel
          var value int32 = features[p]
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

func main() {}
