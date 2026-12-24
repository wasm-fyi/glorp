function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Resamples irregular encoder readings using monotone cubic interpolation and tracks acceleration changes.
const timestamps = new Int32Array(new ArrayBuffer(4 * 192), 0, 192)
const positions = new Int32Array(new ArrayBuffer(4 * 192), 0, 192)
const tangent = new Int32Array(new ArrayBuffer(4 * 192), 0, 192)

function __workloadChecksum() {
  let digest = 17
  let shaft = 0
  while (shaft < 36) {
    let tick = 0
    let value = 2048
    let point = 0
    while (point < 192) {
      tick = tick + 4 + (point * 41 + shaft * 29 + quot(point, 17) * 11) % 17
      let speed = (point * 17 + shaft * 31 + quot(point, 23) * 7) % 71 - 30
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
        tangent[point] = quot((left + right) * 64, dtl + dtr)
        let low = quot(left * 64, dtl)
        let high = quot(right * 64, dtr)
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
    let span = 0
    let filtered = positions[0]
    let previous = positions[0]
    let last_slope = 0
    tick = timestamps[0]
    while (tick < timestamps[191]) {
      while (timestamps[span + 1] <= tick) {
        span = span + 1
      }
      let interval = timestamps[span + 1] - timestamps[span]
      let offset = quot((tick - timestamps[span]) * 64, interval)
      let t2 = quot(offset * offset, 64)
      let t3 = quot(t2 * offset, 64)
      let a = 2 * t3 - 3 * t2 + 64
      let b = t3 - 2 * t2 + offset
      let c = 3 * t2 - 2 * t3
      let d = t3 - t2
      let left_slope = quot(tangent[span] * interval, 64)
      let right_slope = quot(tangent[span + 1] * interval, 64)
      value = quot(a * positions[span] + b * left_slope + c * positions[span + 1] + d * right_slope, 64)
      filtered = quot(3 * filtered + value, 4)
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
