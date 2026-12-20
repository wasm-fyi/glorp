package main

var timestamps [192]int32
var positions [192]int32
var tangent [192]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Resamples irregular encoder readings using monotone cubic interpolation and tracks acceleration changes.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var shaft int32 = 0
  for (shaft < 36) {
    var tick int32 = 0
    var value int32 = 2048
    var point int32 = 0
    for (point < 192) {
      tick = tick + 4 + (point * 41 + shaft * 29 + (point / 17) * 11) % 17
      var speed int32 = (point * 17 + shaft * 31 + (point / 23) * 7) % 71 - 30
      value = value + speed
      timestamps[point] = tick
      positions[point] = value
      tangent[point] = 0
      point = point + 1
    }
    point = 1
    for (point < 191) {
      var left int32 = positions[point] - positions[point - 1]
      var right int32 = positions[point + 1] - positions[point]
      if (left * right > 0) {
        var dtl int32 = timestamps[point] - timestamps[point - 1]
        var dtr int32 = timestamps[point + 1] - timestamps[point]
        tangent[point] = (left + right) * 64 / (dtl + dtr)
        var low int32 = left * 64 / dtl
        var high int32 = right * 64 / dtr
        if (low < 0) {
          low = 0 - low
        }
        if (high < 0) {
          high = 0 - high
        }
        if (high < low) {
          low = high
        }
        if (tangent[point] > 2 * low) {
          tangent[point] = 2 * low
        }
        if (tangent[point] < 0 - 2 * low) {
          tangent[point] = 0 - 2 * low
        }
      }
      point = point + 1
    }
    var span int32 = 0
    var filtered int32 = positions[0]
    var previous int32 = positions[0]
    var last_slope int32 = 0
    tick = timestamps[0]
    for (tick < timestamps[191]) {
      for (timestamps[span + 1] <= tick) {
        span = span + 1
      }
      var interval int32 = timestamps[span + 1] - timestamps[span]
      var offset int32 = (tick - timestamps[span]) * 64 / interval
      var t2 int32 = offset * offset / 64
      var t3 int32 = t2 * offset / 64
      var a int32 = 2 * t3 - 3 * t2 + 64
      var b int32 = t3 - 2 * t2 + offset
      var c int32 = 3 * t2 - 2 * t3
      var d int32 = t3 - t2
      var left_slope int32 = tangent[span] * interval / 64
      var right_slope int32 = tangent[span + 1] * interval / 64
      value = (a * positions[span] + b * left_slope + c * positions[span + 1] + d * right_slope) / 64
      filtered = (3 * filtered + value) / 4
      var slope int32 = filtered - previous
      var acceleration int32 = slope - last_slope
      digest = mix(digest, 8192 + filtered * 2 + acceleration)
      previous = filtered
      last_slope = slope
      tick = tick + 3
    }
    shaft = shaft + 1
  }
  return digest
}

func main() {}
