package main

var extrema [3072]int32
var cycle_histogram [144]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Extracts reversals from noisy strain gauge traces and applies four-point rainflow fatigue counting.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var sensor int32 = 0
  for (sensor < 32) {
    var bucket int32 = 0
    for (bucket < 144) {
      cycle_histogram[bucket] = 0
      bucket = bucket + 1
    }
    var count int32 = 0
    var direction int32 = 0
    var prev int32 = 0
    var sample int32 = 0
    for (sample < 3072) {
      var phase int32 = (sample * (3 + sensor % 5)) % 190
      if (phase > 95) {
        phase = 190 - phase
      }
      var reading int32 = 768 + phase * (5 + (sample / 317) % 5) + (sample * 19 + sensor * 71) % 143
      var following int32 = 0
      if (reading > prev) {
        following = 1
      } else if (reading < prev) {
        following = 2
      }
      var reversal int32 = 0
      if (sample == 0) {
        reversal = 1
        following = 0
        prev = reading
      } else if (direction != 0 && following != 0 && direction != following) {
        reversal = 1
      }
      if (reversal > 0) {
        extrema[count] = prev
        count = count + 1
        var more int32 = 1
        for (count >= 4 && more > 0) {
          var left int32 = extrema[count - 3] - extrema[count - 4]
          var middle int32 = extrema[count - 2] - extrema[count - 3]
          var right int32 = extrema[count - 1] - extrema[count - 2]
          if (left < 0) {
            left = 0 - left
          }
          if (middle < 0) {
            middle = 0 - middle
          }
          if (right < 0) {
            right = 0 - right
          }
          if (middle <= left && middle <= right) {
            bucket = middle / 8
            cycle_histogram[bucket] = cycle_histogram[bucket] + 2
            extrema[count - 3] = extrema[count - 1]
            count = count - 2
          } else {
            more = 0
          }
        }
      }
      if (following > 0) {
        direction = following
      }
      prev = reading
      sample = sample + 1
    }
    if (prev != extrema[count - 1]) {
      extrema[count] = prev
      count = count + 1
    }
    var i int32 = 1
    for (i < count) {
      var partial int32 = extrema[i] - extrema[i - 1]
      if (partial < 0) {
        partial = 0 - partial
      }
      bucket = partial / 8
      cycle_histogram[bucket] = cycle_histogram[bucket] + 1
      i = i + 1
    }
    bucket = 0
    for (bucket < 144) {
      digest = mix(digest, cycle_histogram[bucket])
      bucket = bucket + 1
    }
    sensor = sensor + 1
  }
  return digest
}

func main() {}
