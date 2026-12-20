package main

extrema: [3072]i32
cycle_histogram: [144]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Extracts reversals from noisy strain gauge traces and applies four-point rainflow fatigue counting.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  sensor: i32 = 0
  for (sensor < 32) {
    bucket: i32 = 0
    for (bucket < 144) {
      cycle_histogram[bucket] = 0
      bucket = bucket + 1
    }
    count: i32 = 0
    direction: i32 = 0
    prev: i32 = 0
    sample: i32 = 0
    for (sample < 3072) {
      phase: i32 = (sample * (3 + sensor % 5)) % 190
      if (phase > 95) {
        phase = 190 - phase
      }
      reading: i32 = 768 + phase * (5 + (sample / 317) % 5) + (sample * 19 + sensor * 71) % 143
      following: i32 = 0
      if (reading > prev) {
        following = 1
      } else if (reading < prev) {
        following = 2
      }
      reversal: i32 = 0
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
        more: i32 = 1
        for (count >= 4 && more > 0) {
          left: i32 = extrema[count - 3] - extrema[count - 4]
          middle: i32 = extrema[count - 2] - extrema[count - 3]
          right: i32 = extrema[count - 1] - extrema[count - 2]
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
            bucket = middle / 8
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
    i: i32 = 1
    for (i < count) {
      partial: i32 = extrema[i] - extrema[i - 1]
      if (partial < 0) {
        partial = 0 - partial
      }
      bucket = partial / 8
      cycle_histogram[bucket] = cycle_histogram[bucket] + 1
      i = i + 1
    }
    bucket = 0
    for (bucket < 144) {
      digest = mix(digest, cycle_histogram[bucket])
      bucket = bucket + 1
    }
    sensor = sensor + 1
  }
  return digest
}
