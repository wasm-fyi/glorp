package main

moisture: [128]i32
duty: [128]i32
flow: [128]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Integrates water usage and threshold driven valve duty in a multi-zone orchard across varying soil retention.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  weather: i32 = 0
  for (weather < 36) {
    duty = {}
    flow = {}
    sector: i32 = 0
    sector = 0
    for (sector < 128) {
      moisture[sector] = (19 * sector + 23 * weather) % 213 + 310
      sector = sector + 1
    }
    tick: i32 = 0
    for (tick < 218) {
      sector = 0
      for (sector < 128) {
        dry: i32 = (17 * sector + 11 * tick + weather * 5) % 14 + 2
        rain_amount: i32 = (7 * tick + weather * 19) % 89
        if (rain_amount < 9) {
          dry = dry - 17
        }
        if (moisture[sector] < 290 && duty[sector] < 5) {
          duty[sector] = duty[sector] + 1
        } else if (moisture[sector] > 431 && duty[sector] > 0) {
          duty[sector] = duty[sector] - 1
        }
        delivered: i32 = duty[sector] * (3 + sector % 4)
        flow[sector] = flow[sector] + delivered
        moisture[sector] = moisture[sector] - dry + delivered
        sector = sector + 1
      }
      tick = tick + 1
    }
    sector = 0
    for (sector < 128) {
      digest = mix(digest, moisture[sector] + flow[sector] * 3 + duty[sector])
      sector = sector + 1
    }
    weather = weather + 1
  }
  return digest
}
