// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Repairs short sensor impulses using two-level rolling histograms and median-centered deviation thresholds.
///|
pub fn benchmark() -> Int {
  let window : FixedArray[Int] = FixedArray::make(128, 0)
  let histogram : FixedArray[Int] = FixedArray::make(256, 0)
  let buckets : FixedArray[Int] = FixedArray::make(16, 0)
  let mut digest = 17
  let mut channel = 0
  while (channel < 28) {
    let mut value = 0
    while (value < 256) {
      histogram[value] = 0
      value = value + 1
    }
    let mut group = 0
    while (group < 16) {
      buckets[group] = 0
      group = group + 1
    }
    let mut sample = 0
    let mut corrected = 0
    while (sample < 4096) {
      let center = 80 + ((sample / 17) * 19 + channel * 17) % 95
      let mut reading = center + (sample * 97 + channel * 73) % 37 - 18
      if ((sample * 53 + channel * 47 + (sample / 13) * 19) % 83 < 6) {
        reading = (sample * 97 + channel * 19) % 256
      }
      let cursor = sample % 128
      let mut count = sample + 1
      if (sample >= 128) {
        let dropped = window[cursor]
        histogram[dropped] = histogram[dropped] - 1
        group = dropped / 16
        buckets[group] = buckets[group] - 1
        count = 128
      }
      window[cursor] = reading
      histogram[reading] = histogram[reading] + 1
      group = reading / 16
      buckets[group] = buckets[group] + 1
      let mut rank = (count + 1) / 2
      group = 0
      while (rank > buckets[group]) {
        rank = rank - buckets[group]
        group = group + 1
      }
      let mut median = 16 * group
      while (rank > histogram[median]) {
        rank = rank - histogram[median]
        median = median + 1
      }
      let mut diff = reading - median
      if (diff < 0) {
        diff = 0 - diff
      }
      if (diff > 43 + channel % 11) {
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
