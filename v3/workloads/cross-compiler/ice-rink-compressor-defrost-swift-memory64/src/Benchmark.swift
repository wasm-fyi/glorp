private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Models refrigeration hysteresis and staggered defrost schedules for a series of rink compressor circuits.
private var cooling = InlineArray<32, Int32>(repeating: 0)
private var evaporator = InlineArray<32, Int32>(repeating: 0)
private var defrost = InlineArray<32, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var week: Int32 = 0
  while (week < 46) {
    var circuit: Int32 = 0
    while (circuit < 32) {
      cooling[Int(circuit)] = 0
      defrost[Int(circuit)] = 0
      circuit = circuit + 1
    }
    circuit = 0
    while (circuit < 32) {
      evaporator[Int(circuit)] = 190 + (17 * circuit + week * 11) % 79
      circuit = circuit + 1
    }
    var clock: Int32 = 0
    while (clock < 1320) {
      var draw: Int32 = 0
      circuit = 0
      while (circuit < 32) {
        var ambient: Int32 = 1 + (9 * (clock / 11) + week * 7 + circuit) % 7
        if ((clock + 23 * circuit) % 137 == 0) {
          defrost[Int(circuit)] = 4 + circuit % 7
        }
        if (defrost[Int(circuit)] > 0) {
          cooling[Int(circuit)] = 0
          defrost[Int(circuit)] = defrost[Int(circuit)] - 1
        } else if (evaporator[Int(circuit)] > 211 + circuit % 11) {
          cooling[Int(circuit)] = 1
        } else if (evaporator[Int(circuit)] < 174 + circuit % 7) {
          cooling[Int(circuit)] = 0
        }
        evaporator[Int(circuit)] = evaporator[Int(circuit)] + ambient - cooling[Int(circuit)] * (5 + circuit % 6)
        draw = draw + cooling[Int(circuit)] * (83 + circuit) + defrost[Int(circuit)] * 9
        circuit = circuit + 1
      }
      if (clock % 13 == 12) {
        digest = mix(digest, draw)
      }
      clock = clock + 1
    }
    week = week + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
