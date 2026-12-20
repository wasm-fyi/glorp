package main

electrical_load: [128]i32
illumination: [128]i32
dimming: [128]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Runs neighborhood streetlight dimming with feeder caps, illumination constraints and temporally smoothed readings.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  city: i32 = 0
  for (city < 26) {
    electrical_load = {}
    dimming = {}
    lamp: i32 = 0
    step_id: i32 = 0
    for (step_id < 217) {
      lamp = 0
      for (lamp < 128) {
        illumination[lamp] = 36 + (31 * lamp + 13 * step_id + 79 * city) % 144
        lamp = lamp + 1
      }
      feeder: i32 = 0
      for (feeder < 16) {
        consumed: i32 = 0
        idx: i32 = 0
        for (idx < 8) {
          lamp = 8 * feeder + idx
          need: i32 = (illumination[lamp] + illumination[(lamp + 127) % 128]) / 2
          if (need < 100 && dimming[lamp] < 7 && consumed < 182) {
            dimming[lamp] = dimming[lamp] + 1
          } else if ((need > 110 || consumed > 194) && dimming[lamp] > 0) {
            dimming[lamp] = dimming[lamp] - 1
          }
          power: i32 = 3 + 5 * dimming[lamp]
          electrical_load[lamp] = (electrical_load[lamp] * 7 + power * 16) / 8
          consumed = consumed + power
          idx = idx + 1
        }
        feeder = feeder + 1
      }
      step_id = step_id + 1
    }
    lamp = 0
    for (lamp < 128) {
      digest = mix(digest, electrical_load[lamp] * 9 + dimming[lamp])
      lamp = lamp + 1
    }
    city = city + 1
  }
  return digest
}
