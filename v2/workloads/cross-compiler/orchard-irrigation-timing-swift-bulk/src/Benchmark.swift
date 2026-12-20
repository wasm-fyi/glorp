private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Integrates water usage and threshold driven valve duty in a multi-zone orchard across varying soil retention.
private var moisture = InlineArray<128, Int>(repeating: 0)
private var duty = InlineArray<128, Int>(repeating: 0)
private var flow = InlineArray<128, Int>(repeating: 0)
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var weather = 0
  while (weather < 36) {
    var sector = 0
    while (sector < 128) {
      duty[sector] = 0
      flow[sector] = 0
      sector = sector + 1
    }
    sector = 0
    while (sector < 128) {
      moisture[sector] = (19 * sector + 23 * weather) % 213 + 310
      sector = sector + 1
    }
    var tick = 0
    while (tick < 218) {
      sector = 0
      while (sector < 128) {
        var dry = (17 * sector + 11 * tick + weather * 5) % 14 + 2
        var rain_amount = (7 * tick + weather * 19) % 89
        if (rain_amount < 9) {
          dry = dry - 17
        }
        if (moisture[sector] < 290 && duty[sector] < 5) {
          duty[sector] = duty[sector] + 1
        } else if (moisture[sector] > 431 && duty[sector] > 0) {
          duty[sector] = duty[sector] - 1
        }
        var delivered = duty[sector] * (3 + sector % 4)
        flow[sector] = flow[sector] + delivered
        moisture[sector] = moisture[sector] - dry + delivered
        sector = sector + 1
      }
      tick = tick + 1
    }
    sector = 0
    while (sector < 128) {
      digest = mix(digest, moisture[sector] + flow[sector] * 3 + duty[sector])
      sector = sector + 1
    }
    weather = weather + 1
  }
  return digest
}
