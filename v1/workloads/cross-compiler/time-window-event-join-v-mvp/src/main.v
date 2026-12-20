module main

__global (
    timestamps []int
    codes []int
    amounts []int
    active []int
    total_value []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Joins observations across timestamp streams with a sliding keyed window and independent value sums.
@[export: 'benchmark']
fn benchmark() int {
    if timestamps.len == 0 {
        timestamps = []int{len: 3072, init: 0}
    }
    if codes.len == 0 {
        codes = []int{len: 3072, init: 0}
    }
    if amounts.len == 0 {
        amounts = []int{len: 3072, init: 0}
    }
    if active.len == 0 {
        active = []int{len: 96, init: 0}
    }
    if total_value.len == 0 {
        total_value = []int{len: 96, init: 0}
    }
  mut digest := 17
  mut scenario := 0
  for scenario < 35 {
    mut key := 0
    for key < 96 {
      active[key] = 0
      total_value[key] = 0
      key = key + 1
    }
    mut sensor_time := 0
    mut item := 0
    for item < 3072 {
      sensor_time = sensor_time + (item * 17 + scenario * 23 + (item / 19) * 31) % 9
      timestamps[item] = sensor_time
      codes[item] = (item * 119 + scenario * 61 + (item / 13) * 31) % 96
      amounts[item] = 2 + (item * 97 + scenario * 23) % 193
      item = item + 1
    }
    mut lower := 0
    mut upper := 0
    mut query_time := 0
    mut query_id := 0
    for query_id < 2048 {
      query_time = query_time + (query_id * 29 + scenario * 47 + (query_id / 17) * 13) % 13
      mut until := query_time + 15
      mut after := query_time - 35
      mut adding := 1
      for upper < 3072 && adding > 0 {
        if timestamps[upper] <= until {
          key = codes[upper]
          active[key] = active[key] + 1
          total_value[key] = total_value[key] + amounts[upper]
          upper = upper + 1
        } else {
          adding = 0
        }
      }
      mut removing := 1
      for lower < upper && removing > 0 {
        if timestamps[lower] < after {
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
