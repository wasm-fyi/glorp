package main

past_input: [89]i32
past_output: [89]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Fits rolling fixed-point sensor calibration lines, predicting each incoming sample before updating the window.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  channel: i32 = 0
  for (channel < 32) {
    n: i32 = 0
    slot: i32 = 0
    sx: i32 = 0
    sy: i32 = 0
    sxx: i32 = 0
    sxy: i32 = 0
    t: i32 = 0
    for (t < 8192) {
      input_value: i32 = (t * 37 + channel * 13 + (t / 41) * 17) % 128
      response: i32 = 160 + input_value * (4 + (t / 641 + channel) % 5) + (t * 113 + channel * 31) % 61
      if (n > 4) {
        variance: i32 = n * sxx - sx * sx
        covariance: i32 = n * sxy - sx * sy
        slope: i32 = 0
        if (variance > 0) {
          slope = (4 * covariance) / variance
        }
        center: i32 = sy / n
        origin: i32 = sx / n
        forecast: i32 = center + (slope * (input_value - origin)) / 4
        deviation: i32 = response - forecast
        if (deviation < 0) {
          deviation = 0 - deviation
        }
        digest = mix(digest, deviation * 31 + 4 * forecast + 8192)
      }
      if (n == 89) {
        old_x: i32 = past_input[slot]
        old_y: i32 = past_output[slot]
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
