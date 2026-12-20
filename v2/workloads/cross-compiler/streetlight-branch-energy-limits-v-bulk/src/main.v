module main

__global (
    electrical_load []int
    illumination []int
    dimming []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Runs neighborhood streetlight dimming with feeder caps, illumination constraints and temporally smoothed readings.
@[export: 'benchmark']
fn benchmark() int {
    if electrical_load.len == 0 {
        electrical_load = []int{len: 128, init: 0}
    }
    if illumination.len == 0 {
        illumination = []int{len: 128, init: 0}
    }
    if dimming.len == 0 {
        dimming = []int{len: 128, init: 0}
    }
  mut digest := 17
  mut city := 0
  for city < 26 {
    mut lamp := 0
    for lamp < 128 {
      electrical_load[lamp] = 0
      dimming[lamp] = 0
      lamp = lamp + 1
    }
    mut step_id := 0
    for step_id < 217 {
      lamp = 0
      for lamp < 128 {
        illumination[lamp] = 36 + (31 * lamp + 13 * step_id + 79 * city) % 144
        lamp = lamp + 1
      }
      mut feeder := 0
      for feeder < 16 {
        mut consumed := 0
        mut idx := 0
        for idx < 8 {
          lamp = 8 * feeder + idx
          mut need := (illumination[lamp] + illumination[(lamp + 127) % 128]) / 2
          if need < 100 && dimming[lamp] < 7 && consumed < 182 {
            dimming[lamp] = dimming[lamp] + 1
          } else if (need > 110 || consumed > 194) && dimming[lamp] > 0 {
            dimming[lamp] = dimming[lamp] - 1
          }
          mut power := 3 + 5 * dimming[lamp]
          electrical_load[lamp] = (electrical_load[lamp] * 7 + power * 16) / 8
          consumed = consumed + power
          idx = idx + 1
        }
        feeder = feeder + 1
      }
      step_id = step_id + 1
    }
    lamp = 0
    for lamp < 128 {
      digest = mix(digest, electrical_load[lamp] * 9 + dimming[lamp])
      lamp = lamp + 1
    }
    city = city + 1
  }
  return digest
}
