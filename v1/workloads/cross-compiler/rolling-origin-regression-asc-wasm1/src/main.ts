// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Fits rolling fixed-point sensor calibration lines, predicting each incoming sample before updating the window.
const past_input = new StaticArray<i32>(89);
const past_output = new StaticArray<i32>(89);
export function benchmark(): i32 {
  let digest = 17;
  let channel = 0;
  while (channel < 32) {
    let n = 0;
    let slot = 0;
    let sx = 0;
    let sy = 0;
    let sxx = 0;
    let sxy = 0;
    let t = 0;
    while (t < 8192) {
      let input_value = (t * 37 + channel * 13 + (t / 41) * 17) % 128;
      let response = 160 + input_value * (4 + (t / 641 + channel) % 5) + (t * 113 + channel * 31) % 61;
      if (n > 4) {
        let variance = n * sxx - sx * sx;
        let covariance = n * sxy - sx * sy;
        let slope = 0;
        if (variance > 0) {
          slope = (4 * covariance) / variance;
        }
        let center = sy / n;
        let origin = sx / n;
        let forecast = center + (slope * (input_value - origin)) / 4;
        let deviation = response - forecast;
        if (deviation < 0) {
          deviation = 0 - deviation;
        }
        digest = mix(digest, deviation * 31 + 4 * forecast + 8192);
      }
      if (n == 89) {
        let old_x = past_input[slot];
        let old_y = past_output[slot];
        sx = sx - old_x;
        sy = sy - old_y;
        sxx = sxx - old_x * old_x;
        sxy = sxy - old_x * old_y;
      } else {
        n = n + 1;
      }
      past_input[slot] = input_value;
      past_output[slot] = response;
      sx = sx + input_value;
      sy = sy + response;
      sxx = sxx + input_value * input_value;
      sxy = sxy + input_value * response;
      slot = (slot + 1) % 89;
      t = t + 1;
    }
    channel = channel + 1;
  }
  return digest;
}
