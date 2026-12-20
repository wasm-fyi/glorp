package main

var moisture [128]int32
var duty [128]int32
var flow [128]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Integrates water usage and threshold driven valve duty in a multi-zone orchard across varying soil retention.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var weather int32 = 0
  for (weather < 36) {
    clear(duty[:])
    clear(flow[:])
    var sector int32 = 0
    sector = 0
    for (sector < 128) {
      moisture[sector] = (19 * sector + 23 * weather) % 213 + 310
      sector = sector + 1
    }
    var tick int32 = 0
    for (tick < 218) {
      sector = 0
      for (sector < 128) {
        var dry int32 = (17 * sector + 11 * tick + weather * 5) % 14 + 2
        var rain_amount int32 = (7 * tick + weather * 19) % 89
        if (rain_amount < 9) {
          dry = dry - 17
        }
        if (moisture[sector] < 290 && duty[sector] < 5) {
          duty[sector] = duty[sector] + 1
        } else if (moisture[sector] > 431 && duty[sector] > 0) {
          duty[sector] = duty[sector] - 1
        }
        var delivered int32 = duty[sector] * (3 + sector % 4)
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

func main() {}
