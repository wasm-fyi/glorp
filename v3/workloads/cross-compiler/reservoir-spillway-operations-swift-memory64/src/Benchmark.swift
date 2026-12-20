private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Simulates daily river-cascade dispatch under turbine ramp limits, spill events, and minimum downstream flow.
private var pool = InlineArray<48, Int32>(repeating: 0)
private var previous_release = InlineArray<48, Int32>(repeating: 0)
private var capacity = InlineArray<48, Int32>(repeating: 0)
private var irrigation_shortfall = InlineArray<48, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var basin: Int32 = 0
  while (basin < 24) {
    var station: Int32 = 0
    while (station < 48) {
      capacity[Int(station)] = 11000 + (station * 1717 + basin * 1277) % 27001
      pool[Int(station)] = capacity[Int(station)] * 2 / 3
      previous_release[Int(station)] = 0
      irrigation_shortfall[Int(station)] = 0
      station = station + 1
    }
    var day: Int32 = 0
    while (day < 365) {
      var upstream: Int32 = 0
      var storm_cycle: Int32 = (day * 13 + day / 17 + basin * 31) % 97
      var energy: Int32 = 0
      var overflow: Int32 = 0
      station = 0
      while (station < 48) {
        var inflow: Int32 = (day * 151 + station * 83 + basin * 47) % 989
        if (storm_cycle > 78 && (station * 19 + day * 7) % 39 < 23) {
          inflow = inflow + 1017 + storm_cycle * 43
        }
        var demand: Int32 = 850 + (station * 59 + basin * 173 + day * 23) % 2400
        var stored: Int32 = pool[Int(station)] + upstream + inflow
        var reserve: Int32 = capacity[Int(station)] / 7
        var target: Int32 = (stored - reserve) / 6 + station % 11 * 73
        var release: Int32 = target
        var ramp: Int32 = 230 + (station * 17 + basin * 7) % 200
        if (release > previous_release[Int(station)] + ramp) {
          release = previous_release[Int(station)] + ramp
        }
        if (release < previous_release[Int(station)] - ramp) {
          release = previous_release[Int(station)] - ramp
        }
        if (release < 0) {
          release = 0
        }
        if (release > stored) {
          release = stored
        }
        if (release > 3460) {
          release = 3460
        }
        var remaining: Int32 = stored - release
        var spill: Int32 = 0
        if (remaining > capacity[Int(station)]) {
          spill = remaining - capacity[Int(station)]
          remaining = capacity[Int(station)]
        }
        var supply: Int32 = release + spill
        if (supply < demand) {
          irrigation_shortfall[Int(station)] = irrigation_shortfall[Int(station)] + demand - supply
        }
        var allocation: Int32 = demand
        if (allocation > supply / 3) {
          allocation = supply / 3
        }
        upstream = supply - allocation
        energy = energy + release * (12 + remaining / 1024)
        overflow = overflow + spill
        pool[Int(station)] = remaining
        previous_release[Int(station)] = release
        station = station + 1
      }
      digest = mix(digest, energy)
      digest = mix(digest, overflow)
      day = day + 1
    }
    station = 0
    while (station < 48) {
      digest = mix(digest, pool[Int(station)])
      digest = mix(digest, irrigation_shortfall[Int(station)])
      station = station + 1
    }
    basin = basin + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
