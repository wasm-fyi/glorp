// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Searches displaced block candidates with a sum-of-absolute-differences cost and motion tie-breaking.
///|
pub fn benchmark() -> Int {
  let first_frame : FixedArray[Int] = FixedArray::make(3072, 0)
  let second_frame : FixedArray[Int] = FixedArray::make(3072, 0)
  let mut digest = 17
  let mut pair_id = 0
  while (pair_id < 18) {
    let mut sample = 0
    while (sample < 3072) {
      let y = sample / 64
      let x = sample % 64
      first_frame[sample] = (x * 97 + y * 131 + (x / 9) * (y / 7) * 43 + pair_id * 19) % 256
      sample = sample + 1
    }
    sample = 0
    while (sample < 3072) {
      let y = sample / 64
      let x = sample % 64
      let sx = (x + 64 + (x / 21) * 2 - pair_id % 5 - 1) % 64
      let sy = (y + 48 + (y / 17) * 3 - pair_id % 7 - 1) % 48
      second_frame[sample] = (first_frame[sy * 64 + sx] + (sample * 17 + pair_id * 19) % 7) % 256
      sample = sample + 1
    }
    let mut y = 4
    while (y < 36) {
      let mut x = 4
      while (x < 52) {
        let mut vertical = 0
        let mut winner = 100000
        let mut mv = 0
        while (vertical < 9) {
          let mut horizontal = 0
          while (horizontal < 9) {
            let fx = x + horizontal - 4
            let fy = y + vertical - 4
            let mut error_value = 0
            let mut j = 0
            while (j < 8) {
              let mut i = 0
              while (i < 8) {
                let mut diff = first_frame[(fy + j) * 64 + fx + i] - second_frame[(y + j) * 64 + x + i]
                if (diff < 0) {
                  diff = 0 - diff
                }
                error_value = error_value + diff
                i = i + 1
              }
              j = j + 1
            }
            let dx = horizontal - 4
            let dy = vertical - 4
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
