package main

var delta_x [288]int32
var delta_y [288]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Estimates camera translation from sparse feature correspondences with bounded-consensus scoring and a robust refinement.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var frame int32 = 0
  for (frame < 34) {
    var original_x int32 = (frame * 17 + 41) % 73 - 36
    var original_y int32 = (frame * 19 + 71) % 85 - 42
    var i int32 = 0
    for (i < 288) {
      var nx int32 = (i * 37 + frame * 31 + (i / 17) * 19) % 11 - 5
      var ny int32 = (i * 47 + frame * 43 + (i / 19) * 31) % 13 - 6
      if ((i * 71 + frame * 13) % 97 < 27) {
        nx = (i * 71 + frame * 13) % 119 - 59
        ny = (i * 37 + frame * 73) % 139 - 69
      }
      delta_x[i] = original_x + nx
      delta_y[i] = original_y + ny
      i = i + 1
    }
    var trial int32 = 0
    var inlier_best int32 = 0
    var cost_best int32 = 10000000
    var pick_x int32 = 0
    var pick_y int32 = 0
    for (trial < 80) {
      var candidate int32 = (trial * 71 + frame * 31) % 288
      var x int32 = delta_x[candidate]
      var y int32 = delta_y[candidate]
      var count int32 = 0
      var cost int32 = 0
      i = 0
      for (i < 288) {
        var dx int32 = delta_x[i] - x
        var dy int32 = delta_y[i] - y
        var error_value int32 = dx * dx + dy * dy
        if (error_value <= 113) {
          count = count + 1
          cost = cost + error_value
        }
        i = i + 1
      }
      if (count > inlier_best || (count == inlier_best && cost < cost_best)) {
        inlier_best = count
        cost_best = cost
        pick_x = x
        pick_y = y
      }
      trial = trial + 1
    }
    var sum_x int32 = 0
    var sum_y int32 = 0
    i = 0
    for (i < 288) {
      var x int32 = delta_x[i]
      var y int32 = delta_y[i]
      var dx int32 = x - pick_x
      var dy int32 = y - pick_y
      if (dx * dx + dy * dy <= 113) {
        sum_x = sum_x + x
        sum_y = sum_y + y
      }
      i = i + 1
    }
    var center_x int32 = sum_x / inlier_best
    var center_y int32 = sum_y / inlier_best
    digest = mix(digest, center_x + 1024)
    digest = mix(digest, center_y + 1024)
    digest = mix(digest, inlier_best)
    digest = mix(digest, cost_best)
    frame = frame + 1
  }
  return digest
}

func main() {}
