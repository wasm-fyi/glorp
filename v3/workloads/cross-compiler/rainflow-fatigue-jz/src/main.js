function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Extracts reversals from noisy strain gauge traces and applies four-point rainflow fatigue counting.
const extrema = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const cycle_histogram = new Int32Array(new ArrayBuffer(4 * 144), 0, 144)

function __workloadChecksum() {
  let digest = 17
  let sensor = 0
  while (sensor < 32) {
    let bucket = 0
    while (bucket < 144) {
      cycle_histogram[bucket] = 0
      bucket = bucket + 1
    }
    let count = 0
    let direction = 0
    let prev = 0
    let sample = 0
    while (sample < 3072) {
      let phase = (sample * (3 + sensor % 5)) % 190
      if (phase > 95) {
        phase = 190 - phase
      }
      let reading = 768 + phase * (5 + quot(sample, 317) % 5) + (sample * 19 + sensor * 71) % 143
      let following = 0
      if (reading > prev) {
        following = 1
      } else if (reading < prev) {
        following = 2
      }
      let reversal = 0
      if (sample == 0) {
        reversal = 1
        following = 0
        prev = reading
      } else if (direction != 0 && following != 0 && direction != following) {
        reversal = 1
      }
      if (reversal > 0) {
        extrema[count] = prev
        count = count + 1
        let more = 1
        while (count >= 4 && more > 0) {
          let left = extrema[count - 3] - extrema[count - 4]
          let middle = extrema[count - 2] - extrema[count - 3]
          let right = extrema[count - 1] - extrema[count - 2]
          if (left < 0) {
            left = 0 - left
          }
          if (middle < 0) {
            middle = 0 - middle
          }
          if (right < 0) {
            right = 0 - right
          }
          if (middle <= left && middle <= right) {
            bucket = quot(middle, 8)
            cycle_histogram[bucket] = cycle_histogram[bucket] + 2
            extrema[count - 3] = extrema[count - 1]
            count = count - 2
          } else {
            more = 0
          }
        }
      }
      if (following > 0) {
        direction = following
      }
      prev = reading
      sample = sample + 1
    }
    if (prev != extrema[count - 1]) {
      extrema[count] = prev
      count = count + 1
    }
    let i = 1
    while (i < count) {
      let partial = extrema[i] - extrema[i - 1]
      if (partial < 0) {
        partial = 0 - partial
      }
      bucket = quot(partial, 8)
      cycle_histogram[bucket] = cycle_histogram[bucket] + 1
      i = i + 1
    }
    bucket = 0
    while (bucket < 144) {
      digest = mix(digest, cycle_histogram[bucket])
      bucket = bucket + 1
    }
    sensor = sensor + 1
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
