function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Fits rolling fixed-point sensor calibration lines, predicting each incoming sample before updating the window.
const past_input = new Int32Array(new ArrayBuffer(4 * 89), 0, 89)
const past_output = new Int32Array(new ArrayBuffer(4 * 89), 0, 89)

function __workloadChecksum() {
  let digest = 17
  let channel = 0
  while (channel < 32) {
    let n = 0
    let slot = 0
    let sx = 0
    let sy = 0
    let sxx = 0
    let sxy = 0
    let t = 0
    while (t < 8192) {
      let input_value = (t * 37 + channel * 13 + quot(t, 41) * 17) % 128
      let response = 160 + input_value * (4 + (quot(t, 641) + channel) % 5) + (t * 113 + channel * 31) % 61
      if (n > 4) {
        let variance = n * sxx - sx * sx
        let covariance = n * sxy - sx * sy
        let slope = 0
        if (variance > 0) {
          slope = quot(4 * covariance, variance)
        }
        let center = quot(sy, n)
        let origin = quot(sx, n)
        let forecast = center + quot(slope * (input_value - origin), 4)
        let deviation = response - forecast
        if (deviation < 0) {
          deviation = 0 - deviation
        }
        digest = mix(digest, deviation * 31 + 4 * forecast + 8192)
      }
      if (n == 89) {
        let old_x = past_input[slot]
        let old_y = past_output[slot]
        sx = sx - old_x
        sy = sy - old_y
        sxx = sxx - old_x * old_x
        sxy = sxy - old_x * old_y
      } else {
        n = n + 1
      }
      past_input[slot] = input_value
      past_output[slot] = response
      sx = sx + input_value
      sy = sy + response
      sxx = sxx + input_value * input_value
      sxy = sxy + input_value * response
      slot = (slot + 1) % 89
      t = t + 1
    }
    channel = channel + 1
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
