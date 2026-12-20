package main

timestamps: [192]i32
positions: [192]i32
tangent: [192]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Resamples irregular encoder readings using monotone cubic interpolation and tracks acceleration changes.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  shaft: i32 = 0
  for (shaft < 36) {
    tick: i32 = 0
    value: i32 = 2048
    point: i32 = 0
    for (point < 192) {
      tick = tick + 4 + (point * 41 + shaft * 29 + (point / 17) * 11) % 17
      speed: i32 = (point * 17 + shaft * 31 + (point / 23) * 7) % 71 - 30
      value = value + speed
      timestamps[point] = tick
      positions[point] = value
      tangent[point] = 0
      point = point + 1
    }
    point = 1
    for (point < 191) {
      left: i32 = positions[point] - positions[point - 1]
      right: i32 = positions[point + 1] - positions[point]
      if (left * right > 0) {
        dtl: i32 = timestamps[point] - timestamps[point - 1]
        dtr: i32 = timestamps[point + 1] - timestamps[point]
        tangent[point] = (left + right) * 64 / (dtl + dtr)
        low: i32 = left * 64 / dtl
        high: i32 = right * 64 / dtr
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
    span: i32 = 0
    filtered: i32 = positions[0]
    previous: i32 = positions[0]
    last_slope: i32 = 0
    tick = timestamps[0]
    for (tick < timestamps[191]) {
      for (timestamps[span + 1] <= tick) {
        span = span + 1
      }
      interval: i32 = timestamps[span + 1] - timestamps[span]
      offset: i32 = (tick - timestamps[span]) * 64 / interval
      t2: i32 = offset * offset / 64
      t3: i32 = t2 * offset / 64
      a: i32 = 2 * t3 - 3 * t2 + 64
      b: i32 = t3 - 2 * t2 + offset
      c: i32 = 3 * t2 - 2 * t3
      d: i32 = t3 - t2
      left_slope: i32 = tangent[span] * interval / 64
      right_slope: i32 = tangent[span + 1] * interval / 64
      value = (a * positions[span] + b * left_slope + c * positions[span + 1] + d * right_slope) / 64
      filtered = (3 * filtered + value) / 4
      slope: i32 = filtered - previous
      acceleration: i32 = slope - last_slope
      digest = mix(digest, 8192 + filtered * 2 + acceleration)
      previous = filtered
      last_slope = slope
      tick = tick + 3
    }
    shaft = shaft + 1
  }
  return digest
}
