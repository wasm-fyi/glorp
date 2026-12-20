module main

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Tracks planar waypoints with a three-link arm using discrete coordinate descent and joint-motion costs.
fn arm_sine(angle int) int {
  mut q := (angle + 72) % 24
  mut sign := 1
  if q >= 12 {
    q = q - 12
    sign = -1
  }
  if q > 6 {
    q = 12 - q
  }
  mut y := 0
  if q == 1 {
    y = 265
  } else if q == 2 {
    y = 512
  } else if q == 3 {
    y = 724
  } else if q == 4 {
    y = 887
  } else if q == 5 {
    y = 989
  } else if q == 6 {
    y = 1024
  }
  return sign * y
}
fn arm_error(first int, second int, last int, x int, y int) int {
  mut a1 := first
  mut a2 := first + second
  mut a3 := first + second + last
  mut dx := (arm_sine(a1 + 6) * 83 + arm_sine(a2 + 6) * 61 + arm_sine(a3 + 6) * 43) / 1024 - x
  mut dy := (arm_sine(a1) * 83 + arm_sine(a2) * 61 + arm_sine(a3) * 43) / 1024 - y
  return dx * dx + dy * dy
}
@[export: 'benchmark']
fn benchmark() int {
  mut digest := 17
  mut cell := 0
  for cell < 34 {
    mut a := 0
    mut b := 0
    mut c := 0
    mut waypoint := 0
    for waypoint < 160 {
      mut x := (waypoint * 71 + (waypoint / 17) * 19 + cell * 83) % 273 - 136
      mut y := (waypoint * 119 + (waypoint / 11) * 31 + cell * 53) % 273 - 136
      mut error_value := arm_error(a, b, c, x, y)
      mut trial := 0
      for trial < 9 {
        mut candidate := 0
        mut winner := 0
        mut best := error_value
        for candidate < 6 {
          mut direction := 1
          if candidate % 2 == 0 {
            direction = -1
          }
          mut aa := a
          mut bb := b
          mut cc := c
          if candidate < 2 {
            aa = a + direction
          } else if candidate < 4 {
            bb = b + direction
          } else {
            cc = c + direction
          }
          mut score := arm_error(aa, bb, cc, x, y) + 1
          if score < best {
            best = score
            winner = candidate + 1
          }
          candidate = candidate + 1
        }
        if winner > 0 {
          mut adjustment := 1
          if winner % 2 == 1 {
            adjustment = -1
          }
          if winner <= 2 {
            a = (a + 24 + adjustment) % 24
          } else if winner <= 4 {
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
