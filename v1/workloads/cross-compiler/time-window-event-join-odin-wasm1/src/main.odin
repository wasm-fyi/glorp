package main

timestamps: [3072]i32
codes: [3072]i32
amounts: [3072]i32
active: [96]i32
total_value: [96]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Joins observations across timestamp streams with a sliding keyed window and independent value sums.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  scenario: i32 = 0
  for (scenario < 35) {
    key: i32 = 0
    for (key < 96) {
      active[key] = 0
      total_value[key] = 0
      key = key + 1
    }
    sensor_time: i32 = 0
    item: i32 = 0
    for (item < 3072) {
      sensor_time = sensor_time + (item * 17 + scenario * 23 + (item / 19) * 31) % 9
      timestamps[item] = sensor_time
      codes[item] = (item * 119 + scenario * 61 + (item / 13) * 31) % 96
      amounts[item] = 2 + (item * 97 + scenario * 23) % 193
      item = item + 1
    }
    lower: i32 = 0
    upper: i32 = 0
    query_time: i32 = 0
    query_id: i32 = 0
    for (query_id < 2048) {
      query_time = query_time + (query_id * 29 + scenario * 47 + (query_id / 17) * 13) % 13
      until: i32 = query_time + 15
      after: i32 = query_time - 35
      adding: i32 = 1
      for (upper < 3072 && adding > 0) {
        if (timestamps[upper] <= until) {
          key = codes[upper]
          active[key] = active[key] + 1
          total_value[key] = total_value[key] + amounts[upper]
          upper = upper + 1
        } else {
          adding = 0
        }
      }
      removing: i32 = 1
      for (lower < upper && removing > 0) {
        if (timestamps[lower] < after) {
          key = codes[lower]
          active[key] = active[key] - 1
          total_value[key] = total_value[key] - amounts[lower]
          lower = lower + 1
        } else {
          removing = 0
        }
      }
      key = (query_id * 71 + (query_id / 9) * 41 + scenario * 131) % 96
      digest = mix(digest, active[key])
      digest = mix(digest, total_value[key])
      query_id = query_id + 1
    }
    scenario = scenario + 1
  }
  return digest
}
