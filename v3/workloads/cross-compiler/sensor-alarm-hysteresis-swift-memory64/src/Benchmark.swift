private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Classifies sampled equipment alarms with filtered readings, asymmetric thresholds and persistence timers.
private var calibration = InlineArray<64, Int32>(repeating: 0)
private var filtered = InlineArray<64, Int32>(repeating: 0)
private var state_at = InlineArray<64, Int32>(repeating: 0)
private var persistence = InlineArray<64, Int32>(repeating: 0)
private var faults = InlineArray<64, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var installation: Int32 = 0
  while (installation < 28) {
    var station: Int32 = 0
    while (station < 64) {
      calibration[Int(station)] = 100 + (station * 97 + installation * 71) % 281
      filtered[Int(station)] = calibration[Int(station)]
      state_at[Int(station)] = 0
      persistence[Int(station)] = 0
      faults[Int(station)] = 0
      station = station + 1
    }
    var t: Int32 = 0
    while (t < 768) {
      station = 0
      while (station < 64) {
        var phase: Int32 = (t * 17 + station * 31 + installation * 71) % 157
        var signal: Int32 = calibration[Int(station)] + (t * 71 + (t / 27) * 19 + station * 31) % 67 - 31
        if (phase > 91) {
          signal = signal + 81 + (phase * 13 + station * 17) % 61
        }
        if ((station * 47 + installation * 37 + t * 31) % 87 < 3) {
          faults[Int(station)] = faults[Int(station)] + 1
        } else {
          var smoothed: Int32 = (filtered[Int(station)] * 3 + signal) / 4
          filtered[Int(station)] = smoothed
          var state: Int32 = state_at[Int(station)]
          var goal_state: Int32 = state
          var center: Int32 = calibration[Int(station)]
          if (state == 0 && smoothed >= center + 62) {
            goal_state = 1
          } else if (state == 1 && smoothed >= center + 94) {
            goal_state = 2
          } else if (state == 2 && smoothed < center + 75) {
            goal_state = 1
          } else if (state == 1 && smoothed < center + 45) {
            goal_state = 0
          }
          if (state != goal_state) {
            var timer: Int32 = persistence[Int(station)] + 1
            persistence[Int(station)] = timer
            if (timer >= 2 + (station % 5)) {
              state_at[Int(station)] = goal_state
              persistence[Int(station)] = 0
              digest = mix(digest, 192 * t + 3 * station + goal_state)
            }
          } else {
            persistence[Int(station)] = 0
          }
        }
        station = station + 1
      }
      t = t + 1
    }
    station = 0
    while (station < 64) {
      digest = mix(digest, faults[Int(station)])
      digest = mix(digest, filtered[Int(station)])
      station = station + 1
    }
    installation = installation + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
