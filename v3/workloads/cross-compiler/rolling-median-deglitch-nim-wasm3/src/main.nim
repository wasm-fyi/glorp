{.push checks: off.}

var window: array[128, int32]
var histogram: array[256, int32]
var buckets: array[16, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Repairs short sensor impulses using two-level rolling histograms and median-centered deviation thresholds.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var channel: int32 = 0
  while (channel < 28):
    var value: int32 = 0
    while (value < 256):
      histogram[value] = 0
      value = value + 1
    var group: int32 = 0
    while (group < 16):
      buckets[group] = 0
      group = group + 1
    var sample: int32 = 0
    var corrected: int32 = 0
    while (sample < 4096):
      var center: int32 = 80 + ((sample div 17) * 19 + channel * 17) mod 95
      var reading: int32 = center + (sample * 97 + channel * 73) mod 37 - 18
      if ((sample * 53 + channel * 47 + (sample div 13) * 19) mod 83 < 6):
        reading = (sample * 97 + channel * 19) mod 256
      var cursor: int32 = sample mod 128
      var count: int32 = sample + 1
      if (sample >= 128):
        var dropped: int32 = window[cursor]
        histogram[dropped] = histogram[dropped] - 1
        group = dropped div 16
        buckets[group] = buckets[group] - 1
        count = 128
      window[cursor] = reading
      histogram[reading] = histogram[reading] + 1
      group = reading div 16
      buckets[group] = buckets[group] + 1
      var rank: int32 = (count + 1) div 2
      group = 0
      while (rank > buckets[group]):
        rank = rank - buckets[group]
        group = group + 1
      var median: int32 = 16 * group
      while (rank > histogram[median]):
        rank = rank - histogram[median]
        median = median + 1
      var diff: int32 = reading - median
      if (diff < 0):
        diff = 0 - diff
      if (diff > 43 + channel mod 11):
        corrected = corrected + 1
        reading = median
      digest = mix(digest, reading)
      sample = sample + 1
    digest = mix(digest, corrected)
    channel = channel + 1
  return digest
