module main

__global (
    extrema []int
    cycle_histogram []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Extracts reversals from noisy strain gauge traces and applies four-point rainflow fatigue counting.
@[export: 'benchmark']
fn benchmark() int {
    if extrema.len == 0 {
        extrema = []int{len: 3072, init: 0}
    }
    if cycle_histogram.len == 0 {
        cycle_histogram = []int{len: 144, init: 0}
    }
  mut digest := 17
  mut sensor := 0
  for sensor < 32 {
    mut bucket := 0
    for bucket < 144 {
      cycle_histogram[bucket] = 0
      bucket = bucket + 1
    }
    mut count := 0
    mut direction := 0
    mut prev := 0
    mut sample := 0
    for sample < 3072 {
      mut phase := (sample * (3 + sensor % 5)) % 190
      if phase > 95 {
        phase = 190 - phase
      }
      mut reading := 768 + phase * (5 + (sample / 317) % 5) + (sample * 19 + sensor * 71) % 143
      mut following := 0
      if reading > prev {
        following = 1
      } else if reading < prev {
        following = 2
      }
      mut reversal := 0
      if sample == 0 {
        reversal = 1
        following = 0
        prev = reading
      } else if direction != 0 && following != 0 && direction != following {
        reversal = 1
      }
      if reversal > 0 {
        extrema[count] = prev
        count = count + 1
        mut more := 1
        for count >= 4 && more > 0 {
          mut left := extrema[count - 3] - extrema[count - 4]
          mut middle := extrema[count - 2] - extrema[count - 3]
          mut right := extrema[count - 1] - extrema[count - 2]
          if left < 0 {
            left = 0 - left
          }
          if middle < 0 {
            middle = 0 - middle
          }
          if right < 0 {
            right = 0 - right
          }
          if middle <= left && middle <= right {
            bucket = middle / 8
            cycle_histogram[bucket] = cycle_histogram[bucket] + 2
            extrema[count - 3] = extrema[count - 1]
            count = count - 2
          } else {
            more = 0
          }
        }
      }
      if following > 0 {
        direction = following
      }
      prev = reading
      sample = sample + 1
    }
    if prev != extrema[count - 1] {
      extrema[count] = prev
      count = count + 1
    }
    mut i := 1
    for i < count {
      mut partial := extrema[i] - extrema[i - 1]
      if partial < 0 {
        partial = 0 - partial
      }
      bucket = partial / 8
      cycle_histogram[bucket] = cycle_histogram[bucket] + 1
      i = i + 1
    }
    bucket = 0
    for bucket < 144 {
      digest = mix(digest, cycle_histogram[bucket])
      bucket = bucket + 1
    }
    sensor = sensor + 1
  }
  return digest
}
