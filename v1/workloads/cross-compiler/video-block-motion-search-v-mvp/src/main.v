module main

__global (
    first_frame []int
    second_frame []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Searches displaced block candidates with a sum-of-absolute-differences cost and motion tie-breaking.
@[export: 'benchmark']
fn benchmark() int {
    if first_frame.len == 0 {
        first_frame = []int{len: 3072, init: 0}
    }
    if second_frame.len == 0 {
        second_frame = []int{len: 3072, init: 0}
    }
  mut digest := 17
  mut pair_id := 0
  for pair_id < 18 {
    mut sample := 0
    for sample < 3072 {
      mut y := sample / 64
      mut x := sample % 64
      first_frame[sample] = (x * 97 + y * 131 + (x / 9) * (y / 7) * 43 + pair_id * 19) % 256
      sample = sample + 1
    }
    sample = 0
    for sample < 3072 {
      mut y := sample / 64
      mut x := sample % 64
      mut sx := (x + 64 + (x / 21) * 2 - pair_id % 5 - 1) % 64
      mut sy := (y + 48 + (y / 17) * 3 - pair_id % 7 - 1) % 48
      second_frame[sample] = (first_frame[sy * 64 + sx] + (sample * 17 + pair_id * 19) % 7) % 256
      sample = sample + 1
    }
    mut y := 4
    for y < 36 {
      mut x := 4
      for x < 52 {
        mut vertical := 0
        mut winner := 100000
        mut mv := 0
        for vertical < 9 {
          mut horizontal := 0
          for horizontal < 9 {
            mut fx := x + horizontal - 4
            mut fy := y + vertical - 4
            mut error_value := 0
            mut j := 0
            for j < 8 {
              mut i := 0
              for i < 8 {
                mut diff := first_frame[(fy + j) * 64 + fx + i] - second_frame[(y + j) * 64 + x + i]
                if diff < 0 {
                  diff = 0 - diff
                }
                error_value = error_value + diff
                i = i + 1
              }
              j = j + 1
            }
            mut dx := horizontal - 4
            mut dy := vertical - 4
            error_value = error_value * 17 + dx * dx + dy * dy
            if error_value < winner {
              winner = error_value
              mv = 9 * vertical + horizontal
            }
            horizontal = horizontal + 1
          }
          vertical = vertical + 1
        }
        digest = mix(digest, mv)
        digest = mix(digest, winner)
        x = x + 8
      }
      y = y + 8
    }
    pair_id = pair_id + 1
  }
  return digest
}
