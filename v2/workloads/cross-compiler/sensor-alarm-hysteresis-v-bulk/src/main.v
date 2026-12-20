module main

__global (
    calibration []int
    filtered []int
    state_at []int
    persistence []int
    faults []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Classifies sampled equipment alarms with filtered readings, asymmetric thresholds and persistence timers.
@[export: 'benchmark']
fn benchmark() int {
    if calibration.len == 0 {
        calibration = []int{len: 64, init: 0}
    }
    if filtered.len == 0 {
        filtered = []int{len: 64, init: 0}
    }
    if state_at.len == 0 {
        state_at = []int{len: 64, init: 0}
    }
    if persistence.len == 0 {
        persistence = []int{len: 64, init: 0}
    }
    if faults.len == 0 {
        faults = []int{len: 64, init: 0}
    }
  mut digest := 17
  mut installation := 0
  for installation < 28 {
    mut station := 0
    for station < 64 {
      calibration[station] = 100 + (station * 97 + installation * 71) % 281
      filtered[station] = calibration[station]
      state_at[station] = 0
      persistence[station] = 0
      faults[station] = 0
      station = station + 1
    }
    mut t := 0
    for t < 768 {
      station = 0
      for station < 64 {
        mut phase := (t * 17 + station * 31 + installation * 71) % 157
        mut signal := calibration[station] + (t * 71 + (t / 27) * 19 + station * 31) % 67 - 31
        if phase > 91 {
          signal = signal + 81 + (phase * 13 + station * 17) % 61
        }
        if (station * 47 + installation * 37 + t * 31) % 87 < 3 {
          faults[station] = faults[station] + 1
        } else {
          mut smoothed := (filtered[station] * 3 + signal) / 4
          filtered[station] = smoothed
          mut state := state_at[station]
          mut goal_state := state
          mut center := calibration[station]
          if state == 0 && smoothed >= center + 62 {
            goal_state = 1
          } else if state == 1 && smoothed >= center + 94 {
            goal_state = 2
          } else if state == 2 && smoothed < center + 75 {
            goal_state = 1
          } else if state == 1 && smoothed < center + 45 {
            goal_state = 0
          }
          if state != goal_state {
            mut timer := persistence[station] + 1
            persistence[station] = timer
            if timer >= 2 + (station % 5) {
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
    for station < 64 {
      digest = mix(digest, faults[station])
      digest = mix(digest, filtered[station])
      station = station + 1
    }
    installation = installation + 1
  }
  return digest
}
