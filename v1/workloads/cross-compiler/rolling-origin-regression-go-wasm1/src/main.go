package main

var past_input [89]int32
var past_output [89]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Fits rolling fixed-point sensor calibration lines, predicting each incoming sample before updating the window.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var channel int32 = 0
  for (channel < 32) {
    var n int32 = 0
    var slot int32 = 0
    var sx int32 = 0
    var sy int32 = 0
    var sxx int32 = 0
    var sxy int32 = 0
    var t int32 = 0
    for (t < 8192) {
      var input_value int32 = (t * 37 + channel * 13 + (t / 41) * 17) % 128
      var response int32 = 160 + input_value * (4 + (t / 641 + channel) % 5) + (t * 113 + channel * 31) % 61
      if (n > 4) {
        var variance int32 = n * sxx - sx * sx
        var covariance int32 = n * sxy - sx * sy
        var slope int32 = 0
        if (variance > 0) {
          slope = (4 * covariance) / variance
        }
        var center int32 = sy / n
        var origin int32 = sx / n
        var forecast int32 = center + (slope * (input_value - origin)) / 4
        var deviation int32 = response - forecast
        if (deviation < 0) {
          deviation = 0 - deviation
        }
        digest = mix(digest, deviation * 31 + 4 * forecast + 8192)
      }
      if (n == 89) {
        var old_x int32 = past_input[slot]
        var old_y int32 = past_output[slot]
        sx = sx - old_x
        sy = sy - old_y
        sxx = sxx - old_x * old_x
        sxy = sxy - old_x * old_y
      } else {
        n = n + 1
      }
      past_input[slot] = input_value
      past_output[slot] = response
      sx = sx + input_value
      sy = sy + response
      sxx = sxx + input_value * input_value
      sxy = sxy + input_value * response
      slot = (slot + 1) % 89
      t = t + 1
    }
    channel = channel + 1
  }
  return digest
}

func main() {}
