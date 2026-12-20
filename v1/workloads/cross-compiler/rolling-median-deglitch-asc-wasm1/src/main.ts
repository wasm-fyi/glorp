// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Repairs short sensor impulses using two-level rolling histograms and median-centered deviation thresholds.
const window = new StaticArray<i32>(128);
const histogram = new StaticArray<i32>(256);
const buckets = new StaticArray<i32>(16);
export function benchmark(): i32 {
  let digest = 17;
  let channel = 0;
  while (channel < 28) {
    let value = 0;
    while (value < 256) {
      histogram[value] = 0;
      value = value + 1;
    }
    let group = 0;
    while (group < 16) {
      buckets[group] = 0;
      group = group + 1;
    }
    let sample = 0;
    let corrected = 0;
    while (sample < 4096) {
      let center = 80 + ((sample / 17) * 19 + channel * 17) % 95;
      let reading = center + (sample * 97 + channel * 73) % 37 - 18;
      if ((sample * 53 + channel * 47 + (sample / 13) * 19) % 83 < 6) {
        reading = (sample * 97 + channel * 19) % 256;
      }
      let cursor = sample % 128;
      let count = sample + 1;
      if (sample >= 128) {
        let dropped = window[cursor];
        histogram[dropped] = histogram[dropped] - 1;
        group = dropped / 16;
        buckets[group] = buckets[group] - 1;
        count = 128;
      }
      window[cursor] = reading;
      histogram[reading] = histogram[reading] + 1;
      group = reading / 16;
      buckets[group] = buckets[group] + 1;
      let rank = (count + 1) / 2;
      group = 0;
      while (rank > buckets[group]) {
        rank = rank - buckets[group];
        group = group + 1;
      }
      let median = 16 * group;
      while (rank > histogram[median]) {
        rank = rank - histogram[median];
        median = median + 1;
      }
      let diff = reading - median;
      if (diff < 0) {
        diff = 0 - diff;
      }
      if (diff > 43 + channel % 11) {
        corrected = corrected + 1;
        reading = median;
      }
      digest = mix(digest, reading);
      sample = sample + 1;
    }
    digest = mix(digest, corrected);
    channel = channel + 1;
  }
  return digest;
}
