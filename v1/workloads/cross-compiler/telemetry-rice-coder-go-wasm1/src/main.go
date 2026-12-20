package main

var readings [1536]int32
var residuals [1536]int32
var packet [32768]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Compresses bounded sensor residuals with block-adaptive Rice coding and verifies decoded samples.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var record_id int32 = 0
  for (record_id < 24) {
    var offset int32 = 0
    var previous int32 = 1024
    var i int32 = 0
    for (i < 1536) {
      var sample int32 = 960 + (i / 48) * 7 + (i % 48) * (1 + (record_id + i / 193) % 5)
      sample = sample + (i * 11 + record_id * 31) % (3 + (i / 128) % 17)
      var delta int32 = sample - previous
      var code int32 = 2 * delta
      if (delta < 0) {
        code = 0 - 2 * delta - 1
      }
      readings[i] = sample
      residuals[i] = code
      previous = sample
      i = i + 1
    }
    var base int32 = 0
    for (base < 1536) {
      var sum int32 = 0
      i = base
      for (i < base + 48) {
        sum = sum + residuals[i]
        i = i + 1
      }
      var divisor int32 = 1
      for (divisor * 96 < sum) {
        divisor = divisor * 2
      }
      packet[offset] = divisor
      offset = offset + 1
      i = base
      for (i < base + 48) {
        var code int32 = residuals[i]
        var prefix int32 = code / divisor
        for (prefix > 0) {
          packet[offset] = 0
          offset = offset + 1
          prefix = prefix - 1
        }
        packet[offset] = 1
        offset = offset + 1
        var remain int32 = code % divisor
        var weight int32 = 1
        for (weight < divisor) {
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
    for (base < 1536) {
      var divisor int32 = packet[offset]
      offset = offset + 1
      i = base
      for (i < base + 48) {
        var code int32 = 0
        for (packet[offset] == 0) {
          code = code + divisor
          offset = offset + 1
        }
        offset = offset + 1
        var weight int32 = 1
        for (weight < divisor) {
          code = code + weight * packet[offset]
          offset = offset + 1
          weight = weight * 2
        }
        var delta int32 = code / 2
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

func main() {}
