// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Tracks planar waypoints with a three-link arm using discrete coordinate descent and joint-motion costs.
///|
fn arm_sine(angle: Int) -> Int {
  let mut q = (angle + 72) % 24
  let mut sign = 1
  if (q >= 12) {
    q = q - 12
    sign = -1
  }
  if (q > 6) {
    q = 12 - q
  }
  let mut y = 0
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
///|
fn arm_error(first: Int, second: Int, last: Int, x: Int, y: Int) -> Int {
  let a1 = first
  let a2 = first + second
  let a3 = first + second + last
  let dx = (arm_sine(a1 + 6) * 83 + arm_sine(a2 + 6) * 61 + arm_sine(a3 + 6) * 43) / 1024 - x
  let dy = (arm_sine(a1) * 83 + arm_sine(a2) * 61 + arm_sine(a3) * 43) / 1024 - y
  return dx * dx + dy * dy
}
///|
pub fn benchmark() -> Int {
  let mut digest = 17
  let mut cell = 0
  while (cell < 34) {
    let mut a = 0
    let mut b = 0
    let mut c = 0
    let mut waypoint = 0
    while (waypoint < 160) {
      let x = (waypoint * 71 + (waypoint / 17) * 19 + cell * 83) % 273 - 136
      let y = (waypoint * 119 + (waypoint / 11) * 31 + cell * 53) % 273 - 136
      let mut error_value = arm_error(a, b, c, x, y)
      let mut trial = 0
      while (trial < 9) {
        let mut candidate = 0
        let mut winner = 0
        let mut best = error_value
        while (candidate < 6) {
          let mut direction = 1
          if (candidate % 2 == 0) {
            direction = -1
          }
          let mut aa = a
          let mut bb = b
          let mut cc = c
          if (candidate < 2) {
            aa = a + direction
          } else if (candidate < 4) {
            bb = b + direction
          } else {
            cc = c + direction
          }
          let score = arm_error(aa, bb, cc, x, y) + 1
          if (score < best) {
            best = score
            winner = candidate + 1
          }
          candidate = candidate + 1
        }
        if (winner > 0) {
          let mut adjustment = 1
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
