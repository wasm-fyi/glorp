module main

__global (
    window []int
    histogram []int
    buckets []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Repairs short sensor impulses using two-level rolling histograms and median-centered deviation thresholds.
@[export: 'benchmark']
fn benchmark() int {
    if window.len == 0 {
        window = []int{len: 128, init: 0}
    }
    if histogram.len == 0 {
        histogram = []int{len: 256, init: 0}
    }
    if buckets.len == 0 {
        buckets = []int{len: 16, init: 0}
    }
  mut digest := 17
  mut channel := 0
  for channel < 28 {
    mut value := 0
    for value < 256 {
      histogram[value] = 0
      value = value + 1
    }
    mut group := 0
    for group < 16 {
      buckets[group] = 0
      group = group + 1
    }
    mut sample := 0
    mut corrected := 0
    for sample < 4096 {
      mut center := 80 + ((sample / 17) * 19 + channel * 17) % 95
      mut reading := center + (sample * 97 + channel * 73) % 37 - 18
      if (sample * 53 + channel * 47 + (sample / 13) * 19) % 83 < 6 {
        reading = (sample * 97 + channel * 19) % 256
      }
      mut cursor := sample % 128
      mut count := sample + 1
      if sample >= 128 {
        mut dropped := window[cursor]
        histogram[dropped] = histogram[dropped] - 1
        group = dropped / 16
        buckets[group] = buckets[group] - 1
        count = 128
      }
      window[cursor] = reading
      histogram[reading] = histogram[reading] + 1
      group = reading / 16
      buckets[group] = buckets[group] + 1
      mut rank := (count + 1) / 2
      group = 0
      for rank > buckets[group] {
        rank = rank - buckets[group]
        group = group + 1
      }
      mut median := 16 * group
      for rank > histogram[median] {
        rank = rank - histogram[median]
        median = median + 1
      }
      mut diff := reading - median
      if diff < 0 {
        diff = 0 - diff
      }
      if diff > 43 + channel % 11 {
        corrected = corrected + 1
        reading = median
      }
      digest = mix(digest, reading)
      sample = sample + 1
    }
    digest = mix(digest, corrected)
    channel = channel + 1
  }
  return digest
}
