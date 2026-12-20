module main

__global (
    past_input []int
    past_output []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Fits rolling fixed-point sensor calibration lines, predicting each incoming sample before updating the window.
@[export: 'benchmark']
fn benchmark() int {
    if past_input.len == 0 {
        past_input = []int{len: 89, init: 0}
    }
    if past_output.len == 0 {
        past_output = []int{len: 89, init: 0}
    }
  mut digest := 17
  mut channel := 0
  for channel < 32 {
    mut n := 0
    mut slot := 0
    mut sx := 0
    mut sy := 0
    mut sxx := 0
    mut sxy := 0
    mut t := 0
    for t < 8192 {
      mut input_value := (t * 37 + channel * 13 + (t / 41) * 17) % 128
      mut response := 160 + input_value * (4 + (t / 641 + channel) % 5) + (t * 113 + channel * 31) % 61
      if n > 4 {
        mut variance := n * sxx - sx * sx
        mut covariance := n * sxy - sx * sy
        mut slope := 0
        if variance > 0 {
          slope = (4 * covariance) / variance
        }
        mut center := sy / n
        mut origin := sx / n
        mut forecast := center + (slope * (input_value - origin)) / 4
        mut deviation := response - forecast
        if deviation < 0 {
          deviation = 0 - deviation
        }
        digest = mix(digest, deviation * 31 + 4 * forecast + 8192)
      }
      if n == 89 {
        mut old_x := past_input[slot]
        mut old_y := past_output[slot]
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
