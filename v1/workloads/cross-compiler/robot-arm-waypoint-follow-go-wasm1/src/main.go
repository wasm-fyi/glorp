package main


// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Tracks planar waypoints with a three-link arm using discrete coordinate descent and joint-motion costs.
func arm_sine(angle int32) int32 {
  var q int32 = (angle + 72) % 24
  var sign int32 = 1
  if (q >= 12) {
    q = q - 12
    sign = -1
  }
  if (q > 6) {
    q = 12 - q
  }
  var y int32 = 0
  if (q == 1) {
    y = 265
  } else if (q == 2) {
    y = 512
  } else if (q == 3) {
    y = 724
  } else if (q == 4) {
    y = 887
  } else if (q == 5) {
    y = 989
  } else if (q == 6) {
    y = 1024
  }
  return sign * y
}
func arm_error(first int32, second int32, last int32, x int32, y int32) int32 {
  var a1 int32 = first
  var a2 int32 = first + second
  var a3 int32 = first + second + last
  var dx int32 = (arm_sine(a1 + 6) * 83 + arm_sine(a2 + 6) * 61 + arm_sine(a3 + 6) * 43) / 1024 - x
  var dy int32 = (arm_sine(a1) * 83 + arm_sine(a2) * 61 + arm_sine(a3) * 43) / 1024 - y
  return dx * dx + dy * dy
}
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var cell int32 = 0
  for (cell < 34) {
    var a int32 = 0
    var b int32 = 0
    var c int32 = 0
    var waypoint int32 = 0
    for (waypoint < 160) {
      var x int32 = (waypoint * 71 + (waypoint / 17) * 19 + cell * 83) % 273 - 136
      var y int32 = (waypoint * 119 + (waypoint / 11) * 31 + cell * 53) % 273 - 136
      var error_value int32 = arm_error(a, b, c, x, y)
      var trial int32 = 0
      for (trial < 9) {
        var candidate int32 = 0
        var winner int32 = 0
        var best int32 = error_value
        for (candidate < 6) {
          var direction int32 = 1
          if (candidate % 2 == 0) {
            direction = -1
          }
          var aa int32 = a
          var bb int32 = b
          var cc int32 = c
          if (candidate < 2) {
            aa = a + direction
          } else if (candidate < 4) {
            bb = b + direction
          } else {
            cc = c + direction
          }
          var score int32 = arm_error(aa, bb, cc, x, y) + 1
          if (score < best) {
            best = score
            winner = candidate + 1
          }
          candidate = candidate + 1
        }
        if (winner > 0) {
          var adjustment int32 = 1
          if (winner % 2 == 1) {
            adjustment = -1
          }
          if (winner <= 2) {
            a = (a + 24 + adjustment) % 24
          } else if (winner <= 4) {
            b = (b + 24 + adjustment) % 24
          } else {
            c = (c + 24 + adjustment) % 24
          }
          error_value = best - 1
        } else {
          trial = 9
        }
        trial = trial + 1
      }
      digest = mix(digest, a * 576 + b * 24 + c)
      digest = mix(digest, error_value)
      waypoint = waypoint + 1
    }
    cell = cell + 1
  }
  return digest
}

func main() {}
