package main

var first_frame [3072]int32
var second_frame [3072]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Searches displaced block candidates with a sum-of-absolute-differences cost and motion tie-breaking.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var pair_id int32 = 0
  for (pair_id < 18) {
    var sample int32 = 0
    for (sample < 3072) {
      var y int32 = sample / 64
      var x int32 = sample % 64
      first_frame[sample] = (x * 97 + y * 131 + (x / 9) * (y / 7) * 43 + pair_id * 19) % 256
      sample = sample + 1
    }
    sample = 0
    for (sample < 3072) {
      var y int32 = sample / 64
      var x int32 = sample % 64
      var sx int32 = (x + 64 + (x / 21) * 2 - pair_id % 5 - 1) % 64
      var sy int32 = (y + 48 + (y / 17) * 3 - pair_id % 7 - 1) % 48
      second_frame[sample] = (first_frame[sy * 64 + sx] + (sample * 17 + pair_id * 19) % 7) % 256
      sample = sample + 1
    }
    var y int32 = 4
    for (y < 36) {
      var x int32 = 4
      for (x < 52) {
        var vertical int32 = 0
        var winner int32 = 100000
        var mv int32 = 0
        for (vertical < 9) {
          var horizontal int32 = 0
          for (horizontal < 9) {
            var fx int32 = x + horizontal - 4
            var fy int32 = y + vertical - 4
            var error_value int32 = 0
            var j int32 = 0
            for (j < 8) {
              var i int32 = 0
              for (i < 8) {
                var diff int32 = first_frame[(fy + j) * 64 + fx + i] - second_frame[(y + j) * 64 + x + i]
                if (diff < 0) {
                  diff = 0 - diff
                }
                error_value = error_value + diff
                i = i + 1
              }
              j = j + 1
            }
            var dx int32 = horizontal - 4
            var dy int32 = vertical - 4
            error_value = error_value * 17 + dx * dx + dy * dy
            if (error_value < winner) {
              winner = error_value
              mv = 9 * vertical + horizontal
            }
            horizontal = horizontal + 1
          }
          vertical = vertical + 1
        }
        digest = mix(digest, mv)
        digest = mix(digest, winner)
        x = x + 8
      }
      y = y + 8
    }
    pair_id = pair_id + 1
  }
  return digest
}

func main() {}
