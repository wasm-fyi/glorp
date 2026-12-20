private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Integrates water usage and threshold driven valve duty in a multi-zone orchard across varying soil retention.
private var moisture = InlineArray<128, Int32>(repeating: 0)
private var duty = InlineArray<128, Int32>(repeating: 0)
private var flow = InlineArray<128, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var weather: Int32 = 0
  while (weather < 36) {
    var sector: Int32 = 0
    while (sector < 128) {
      duty[Int(sector)] = 0
      flow[Int(sector)] = 0
      sector = sector + 1
    }
    sector = 0
    while (sector < 128) {
      moisture[Int(sector)] = (19 * sector + 23 * weather) % 213 + 310
      sector = sector + 1
    }
    var tick: Int32 = 0
    while (tick < 218) {
      sector = 0
      while (sector < 128) {
        var dry: Int32 = (17 * sector + 11 * tick + weather * 5) % 14 + 2
        var rain_amount: Int32 = (7 * tick + weather * 19) % 89
        if (rain_amount < 9) {
          dry = dry - 17
        }
        if (moisture[Int(sector)] < 290 && duty[Int(sector)] < 5) {
          duty[Int(sector)] = duty[Int(sector)] + 1
        } else if (moisture[Int(sector)] > 431 && duty[Int(sector)] > 0) {
          duty[Int(sector)] = duty[Int(sector)] - 1
        }
        var delivered: Int32 = duty[Int(sector)] * (3 + sector % 4)
        flow[Int(sector)] = flow[Int(sector)] + delivered
        moisture[Int(sector)] = moisture[Int(sector)] - dry + delivered
        sector = sector + 1
      }
      tick = tick + 1
    }
    sector = 0
    while (sector < 128) {
      digest = mix(digest, moisture[Int(sector)] + flow[Int(sector)] * 3 + duty[Int(sector)])
      sector = sector + 1
    }
    weather = weather + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
