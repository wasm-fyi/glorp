package main

first_frame: [3072]i32
second_frame: [3072]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Searches displaced block candidates with a sum-of-absolute-differences cost and motion tie-breaking.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  pair_id: i32 = 0
  for (pair_id < 18) {
    sample: i32 = 0
    for (sample < 3072) {
      y: i32 = sample / 64
      x: i32 = sample % 64
      first_frame[sample] = (x * 97 + y * 131 + (x / 9) * (y / 7) * 43 + pair_id * 19) % 256
      sample = sample + 1
    }
    sample = 0
    for (sample < 3072) {
      y: i32 = sample / 64
      x: i32 = sample % 64
      sx: i32 = (x + 64 + (x / 21) * 2 - pair_id % 5 - 1) % 64
      sy: i32 = (y + 48 + (y / 17) * 3 - pair_id % 7 - 1) % 48
      second_frame[sample] = (first_frame[sy * 64 + sx] + (sample * 17 + pair_id * 19) % 7) % 256
      sample = sample + 1
    }
    y: i32 = 4
    for (y < 36) {
      x: i32 = 4
      for (x < 52) {
        vertical: i32 = 0
        winner: i32 = 100000
        mv: i32 = 0
        for (vertical < 9) {
          horizontal: i32 = 0
          for (horizontal < 9) {
            fx: i32 = x + horizontal - 4
            fy: i32 = y + vertical - 4
            error_value: i32 = 0
            j: i32 = 0
            for (j < 8) {
              i: i32 = 0
              for (i < 8) {
                diff: i32 = first_frame[(fy + j) * 64 + fx + i] - second_frame[(y + j) * 64 + x + i]
                if (diff < 0) {
                  diff = 0 - diff
                }
                error_value = error_value + diff
                i = i + 1
              }
              j = j + 1
            }
            dx: i32 = horizontal - 4
            dy: i32 = vertical - 4
            error_value = error_value * 17 + dx * dx + dy * dy
            if (error_value < winner) {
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
