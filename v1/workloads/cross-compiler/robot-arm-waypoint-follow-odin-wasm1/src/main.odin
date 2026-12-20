package main


// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Tracks planar waypoints with a three-link arm using discrete coordinate descent and joint-motion costs.
arm_sine :: proc "contextless" (angle: i32) -> i32 {
  q: i32 = (angle + 72) % 24
  sign: i32 = 1
  if (q >= 12) {
    q = q - 12
    sign = -1
  }
  if (q > 6) {
    q = 12 - q
  }
  y: i32 = 0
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
arm_error :: proc "contextless" (first: i32, second: i32, last: i32, x: i32, y: i32) -> i32 {
  a1: i32 = first
  a2: i32 = first + second
  a3: i32 = first + second + last
  dx: i32 = (arm_sine(a1 + 6) * 83 + arm_sine(a2 + 6) * 61 + arm_sine(a3 + 6) * 43) / 1024 - x
  dy: i32 = (arm_sine(a1) * 83 + arm_sine(a2) * 61 + arm_sine(a3) * 43) / 1024 - y
  return dx * dx + dy * dy
}
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  cell: i32 = 0
  for (cell < 34) {
    a: i32 = 0
    b: i32 = 0
    c: i32 = 0
    waypoint: i32 = 0
    for (waypoint < 160) {
      x: i32 = (waypoint * 71 + (waypoint / 17) * 19 + cell * 83) % 273 - 136
      y: i32 = (waypoint * 119 + (waypoint / 11) * 31 + cell * 53) % 273 - 136
      error_value: i32 = arm_error(a, b, c, x, y)
      trial: i32 = 0
      for (trial < 9) {
        candidate: i32 = 0
        winner: i32 = 0
        best: i32 = error_value
        for (candidate < 6) {
          direction: i32 = 1
          if (candidate % 2 == 0) {
            direction = -1
          }
          aa: i32 = a
          bb: i32 = b
          cc: i32 = c
          if (candidate < 2) {
            aa = a + direction
          } else if (candidate < 4) {
            bb = b + direction
          } else {
            cc = c + direction
          }
          score: i32 = arm_error(aa, bb, cc, x, y) + 1
          if (score < best) {
            best = score
            winner = candidate + 1
          }
          candidate = candidate + 1
        }
        if (winner > 0) {
          adjustment: i32 = 1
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
