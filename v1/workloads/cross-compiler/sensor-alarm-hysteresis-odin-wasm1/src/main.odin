package main

calibration: [64]i32
filtered: [64]i32
state_at: [64]i32
persistence: [64]i32
faults: [64]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Classifies sampled equipment alarms with filtered readings, asymmetric thresholds and persistence timers.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  installation: i32 = 0
  for (installation < 28) {
    station: i32 = 0
    for (station < 64) {
      calibration[station] = 100 + (station * 97 + installation * 71) % 281
      filtered[station] = calibration[station]
      state_at[station] = 0
      persistence[station] = 0
      faults[station] = 0
      station = station + 1
    }
    t: i32 = 0
    for (t < 768) {
      station = 0
      for (station < 64) {
        phase: i32 = (t * 17 + station * 31 + installation * 71) % 157
        signal: i32 = calibration[station] + (t * 71 + (t / 27) * 19 + station * 31) % 67 - 31
        if (phase > 91) {
          signal = signal + 81 + (phase * 13 + station * 17) % 61
        }
        if ((station * 47 + installation * 37 + t * 31) % 87 < 3) {
          faults[station] = faults[station] + 1
        } else {
          smoothed: i32 = (filtered[station] * 3 + signal) / 4
          filtered[station] = smoothed
          state: i32 = state_at[station]
          goal_state: i32 = state
          center: i32 = calibration[station]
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
            timer: i32 = persistence[station] + 1
            persistence[station] = timer
            if (timer >= 2 + (station % 5)) {
              state_at[station] = goal_state
              persistence[station] = 0
              digest = mix(digest, 192 * t + 3 * station + goal_state)
            }
          } else {
            persistence[station] = 0
          }
        }
        station = station + 1
      }
      t = t + 1
    }
    station = 0
    for (station < 64) {
      digest = mix(digest, faults[station])
      digest = mix(digest, filtered[station])
      station = station + 1
    }
    installation = installation + 1
  }
  return digest
}
