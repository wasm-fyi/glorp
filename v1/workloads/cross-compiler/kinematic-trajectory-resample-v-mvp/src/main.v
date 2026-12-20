module main

__global (
    timestamps []int
    positions []int
    tangent []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Resamples irregular encoder readings using monotone cubic interpolation and tracks acceleration changes.
@[export: 'benchmark']
fn benchmark() int {
    if timestamps.len == 0 {
        timestamps = []int{len: 192, init: 0}
    }
    if positions.len == 0 {
        positions = []int{len: 192, init: 0}
    }
    if tangent.len == 0 {
        tangent = []int{len: 192, init: 0}
    }
  mut digest := 17
  mut shaft := 0
  for shaft < 36 {
    mut tick := 0
    mut value := 2048
    mut point := 0
    for point < 192 {
      tick = tick + 4 + (point * 41 + shaft * 29 + (point / 17) * 11) % 17
      mut speed := (point * 17 + shaft * 31 + (point / 23) * 7) % 71 - 30
      value = value + speed
      timestamps[point] = tick
      positions[point] = value
      tangent[point] = 0
      point = point + 1
    }
    point = 1
    for point < 191 {
      mut left := positions[point] - positions[point - 1]
      mut right := positions[point + 1] - positions[point]
      if left * right > 0 {
        mut dtl := timestamps[point] - timestamps[point - 1]
        mut dtr := timestamps[point + 1] - timestamps[point]
        tangent[point] = (left + right) * 64 / (dtl + dtr)
        mut low := left * 64 / dtl
        mut high := right * 64 / dtr
        if low < 0 {
          low = 0 - low
        }
        if high < 0 {
          high = 0 - high
        }
        if high < low {
          low = high
        }
        if tangent[point] > 2 * low {
          tangent[point] = 2 * low
        }
        if tangent[point] < 0 - 2 * low {
          tangent[point] = 0 - 2 * low
        }
      }
      point = point + 1
    }
    mut span := 0
    mut filtered := positions[0]
    mut previous := positions[0]
    mut last_slope := 0
    tick = timestamps[0]
    for tick < timestamps[191] {
      for timestamps[span + 1] <= tick {
        span = span + 1
      }
      mut interval := timestamps[span + 1] - timestamps[span]
      mut offset := (tick - timestamps[span]) * 64 / interval
      mut t2 := offset * offset / 64
      mut t3 := t2 * offset / 64
      mut a := 2 * t3 - 3 * t2 + 64
      mut b := t3 - 2 * t2 + offset
      mut c := 3 * t2 - 2 * t3
      mut d := t3 - t2
      mut left_slope := tangent[span] * interval / 64
      mut right_slope := tangent[span + 1] * interval / 64
      value = (a * positions[span] + b * left_slope + c * positions[span + 1] + d * right_slope) / 64
      filtered = (3 * filtered + value) / 4
      mut slope := filtered - previous
      mut acceleration := slope - last_slope
      digest = mix(digest, 8192 + filtered * 2 + acceleration)
      previous = filtered
      last_slope = slope
      tick = tick + 3
    }
    shaft = shaft + 1
  }
  return digest
}
