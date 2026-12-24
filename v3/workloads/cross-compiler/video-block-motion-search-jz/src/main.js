function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Searches displaced block candidates with a sum-of-absolute-differences cost and motion tie-breaking.
const first_frame = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const second_frame = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)

function __workloadChecksum() {
  let digest = 17
  let pair_id = 0
  while (pair_id < 18) {
    let sample = 0
    while (sample < 3072) {
      let y = quot(sample, 64)
      let x = sample % 64
      first_frame[sample] = (x * 97 + y * 131 + quot(x, 9) * quot(y, 7) * 43 + pair_id * 19) % 256
      sample = sample + 1
    }
    sample = 0
    while (sample < 3072) {
      let y = quot(sample, 64)
      let x = sample % 64
      let sx = (x + 64 + quot(x, 21) * 2 - pair_id % 5 - 1) % 64
      let sy = (y + 48 + quot(y, 17) * 3 - pair_id % 7 - 1) % 48
      second_frame[sample] = (first_frame[sy * 64 + sx] + (sample * 17 + pair_id * 19) % 7) % 256
      sample = sample + 1
    }
    let y = 4
    while (y < 36) {
      let x = 4
      while (x < 52) {
        let vertical = 0
        let winner = 100000
        let mv = 0
        while (vertical < 9) {
          let horizontal = 0
          while (horizontal < 9) {
            let fx = x + horizontal - 4
            let fy = y + vertical - 4
            let error_value = 0
            let j = 0
            while (j < 8) {
              let i = 0
              while (i < 8) {
                let diff = first_frame[(fy + j) * 64 + fx + i] - second_frame[(y + j) * 64 + x + i]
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
