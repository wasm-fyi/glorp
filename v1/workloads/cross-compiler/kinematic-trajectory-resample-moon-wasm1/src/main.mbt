// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Resamples irregular encoder readings using monotone cubic interpolation and tracks acceleration changes.
///|
pub fn benchmark() -> Int {
  let timestamps : FixedArray[Int] = FixedArray::make(192, 0)
  let positions : FixedArray[Int] = FixedArray::make(192, 0)
  let tangent : FixedArray[Int] = FixedArray::make(192, 0)
  let mut digest = 17
  let mut shaft = 0
  while (shaft < 36) {
    let mut tick = 0
    let mut value = 2048
    let mut point = 0
    while (point < 192) {
      tick = tick + 4 + (point * 41 + shaft * 29 + (point / 17) * 11) % 17
      let speed = (point * 17 + shaft * 31 + (point / 23) * 7) % 71 - 30
      value = value + speed
      timestamps[point] = tick
      positions[point] = value
      tangent[point] = 0
      point = point + 1
    }
    point = 1
    while (point < 191) {
      let left = positions[point] - positions[point - 1]
      let right = positions[point + 1] - positions[point]
      if (left * right > 0) {
        let dtl = timestamps[point] - timestamps[point - 1]
        let dtr = timestamps[point + 1] - timestamps[point]
        tangent[point] = (left + right) * 64 / (dtl + dtr)
        let mut low = left * 64 / dtl
        let mut high = right * 64 / dtr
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
    let mut span = 0
    let mut filtered = positions[0]
    let mut previous = positions[0]
    let mut last_slope = 0
    tick = timestamps[0]
    while (tick < timestamps[191]) {
      while (timestamps[span + 1] <= tick) {
        span = span + 1
      }
      let interval = timestamps[span + 1] - timestamps[span]
      let offset = (tick - timestamps[span]) * 64 / interval
      let t2 = offset * offset / 64
      let t3 = t2 * offset / 64
      let a = 2 * t3 - 3 * t2 + 64
      let b = t3 - 2 * t2 + offset
      let c = 3 * t2 - 2 * t3
      let d = t3 - t2
      let left_slope = tangent[span] * interval / 64
      let right_slope = tangent[span + 1] * interval / 64
      value = (a * positions[span] + b * left_slope + c * positions[span + 1] + d * right_slope) / 64
      filtered = (3 * filtered + value) / 4
      let slope = filtered - previous
      let acceleration = slope - last_slope
      digest = mix(digest, 8192 + filtered * 2 + acceleration)
      previous = filtered
      last_slope = slope
      tick = tick + 3
    }
    shaft = shaft + 1
  }
  return digest
}
