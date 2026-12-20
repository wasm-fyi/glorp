package main

var sample_block [256]int32
var power [256]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Decodes multiplexed instrument channels and ranks dominant Walsh coefficients over synchronized sample blocks.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var instrument int32 = 0
  for (instrument < 32) {
    var bin int32 = 0
    for (bin < 256) {
      power[bin] = 0
      bin = bin + 1
    }
    var frame int32 = 0
    for (frame < 24) {
      var sample int32 = 0
      for (sample < 256) {
        var carriers int32 = 0
        var lane int32 = 1
        for (lane <= 8) {
          var speaker int32 = (instrument * 37 + frame * 11 + lane * 53) % 256
          var code_sign int32 = 1
          var address int32 = sample
          for (address > 0 && speaker > 0) {
            if (address % 2 == 1 && speaker % 2 == 1) {
              code_sign = 0 - code_sign
            }
            address = address / 2
            speaker = speaker / 2
          }
          carriers = carriers + code_sign * (13 + lane * lane + frame % 7)
          lane = lane + 1
        }
        sample_block[sample] = carriers + (sample * 31 + instrument * 13 + frame * 17) % 61 - 30
        sample = sample + 1
      }
      var stride int32 = 1
      for (stride < 256) {
        var group int32 = 0
        for (group < 256) {
          var item int32 = 0
          for (item < stride) {
            var left int32 = group + item
            var right int32 = left + stride
            var a int32 = sample_block[left]
            var b int32 = sample_block[right]
            sample_block[left] = a + b
            sample_block[right] = a - b
            item = item + 1
          }
          group = group + stride * 2
        }
        stride = stride * 2
      }
      bin = 0
      for (bin < 256) {
        var coefficient int32 = sample_block[bin]
        if (coefficient < 0) {
          coefficient = 0 - coefficient
        }
        power[bin] = power[bin] + coefficient
        bin = bin + 1
      }
      frame = frame + 1
    }
    var place int32 = 0
    for (place < 12) {
      var best int32 = 0
      bin = 1
      for (bin < 256) {
        if (power[bin] > power[best]) {
          best = bin
        }
        bin = bin + 1
      }
      digest = mix(digest, best)
      digest = mix(digest, power[best])
      power[best] = 0
      place = place + 1
    }
    instrument = instrument + 1
  }
  return digest
}

func main() {}
