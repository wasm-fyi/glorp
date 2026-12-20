package main

var ground [3072]int32
var exposed [3072]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Computes directional terrain shadows and direct solar exposure from integer horizon envelopes.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var latitude int32 = 0
  for (latitude < 24) {
    var pos int32 = 0
    for (pos < 3072) {
      var x int32 = pos % 64
      var y int32 = pos / 64
      ground[pos] = 45 + ((x / 5) * (y / 7) * 19 + latitude * 53) % 173 + (x * 31 + y * 13 + latitude * 37) % 57
      exposed[pos] = 0
      pos = pos + 1
    }
    var direction int32 = 0
    for (direction < 4) {
      var slope int32 = 3 + (direction * 13 + latitude * 19) % 27
      var lines int32 = 48
      var steps int32 = 64
      if (direction > 1) {
        lines = 64
        steps = 48
      }
      var line_id int32 = 0
      for (line_id < lines) {
        var step_id int32 = 0
        var skyline int32 = 0
        for (step_id < steps) {
          pos = line_id * 64 + step_id
          if (direction == 1) {
            pos = line_id * 64 + 63 - step_id
          } else if (direction == 2) {
            pos = 64 * step_id + line_id
          } else if (direction == 3) {
            pos = 64 * (47 - step_id) + line_id
          }
          var projection int32 = ground[pos] * 16 + slope * step_id
          if (projection >= skyline) {
            exposed[pos] = exposed[pos] + 20 + slope
            skyline = projection
          }
          step_id = step_id + 1
        }
        line_id = line_id + 1
      }
      direction = direction + 1
    }
    pos = 0
    for (pos < 3072) {
      digest = mix(digest, exposed[pos])
      pos = pos + 1
    }
    latitude = latitude + 1
  }
  return digest
}

func main() {}
