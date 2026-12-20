private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Runs neighborhood streetlight dimming with feeder caps, illumination constraints and temporally smoothed readings.
private var electrical_load = InlineArray<128, Int32>(repeating: 0)
private var illumination = InlineArray<128, Int32>(repeating: 0)
private var dimming = InlineArray<128, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var city: Int32 = 0
  while (city < 26) {
    var lamp: Int32 = 0
    while (lamp < 128) {
      electrical_load[Int(lamp)] = 0
      dimming[Int(lamp)] = 0
      lamp = lamp + 1
    }
    var step_id: Int32 = 0
    while (step_id < 217) {
      lamp = 0
      while (lamp < 128) {
        illumination[Int(lamp)] = 36 + (31 * lamp + 13 * step_id + 79 * city) % 144
        lamp = lamp + 1
      }
      var feeder: Int32 = 0
      while (feeder < 16) {
        var consumed: Int32 = 0
        var idx: Int32 = 0
        while (idx < 8) {
          lamp = 8 * feeder + idx
          var need: Int32 = (illumination[Int(lamp)] + illumination[Int((lamp + 127) % 128)]) / 2
          if (need < 100 && dimming[Int(lamp)] < 7 && consumed < 182) {
            dimming[Int(lamp)] = dimming[Int(lamp)] + 1
          } else if ((need > 110 || consumed > 194) && dimming[Int(lamp)] > 0) {
            dimming[Int(lamp)] = dimming[Int(lamp)] - 1
          }
          var power: Int32 = 3 + 5 * dimming[Int(lamp)]
          electrical_load[Int(lamp)] = (electrical_load[Int(lamp)] * 7 + power * 16) / 8
          consumed = consumed + power
          idx = idx + 1
        }
        feeder = feeder + 1
      }
      step_id = step_id + 1
    }
    lamp = 0
    while (lamp < 128) {
      digest = mix(digest, electrical_load[Int(lamp)] * 9 + dimming[Int(lamp)])
      lamp = lamp + 1
    }
    city = city + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
