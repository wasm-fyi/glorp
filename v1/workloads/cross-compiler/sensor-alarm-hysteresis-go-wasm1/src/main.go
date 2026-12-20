package main

var calibration [64]int32
var filtered [64]int32
var state_at [64]int32
var persistence [64]int32
var faults [64]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Classifies sampled equipment alarms with filtered readings, asymmetric thresholds and persistence timers.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var installation int32 = 0
  for (installation < 28) {
    var station int32 = 0
    for (station < 64) {
      calibration[station] = 100 + (station * 97 + installation * 71) % 281
      filtered[station] = calibration[station]
      state_at[station] = 0
      persistence[station] = 0
      faults[station] = 0
      station = station + 1
    }
    var t int32 = 0
    for (t < 768) {
      station = 0
      for (station < 64) {
        var phase int32 = (t * 17 + station * 31 + installation * 71) % 157
        var signal int32 = calibration[station] + (t * 71 + (t / 27) * 19 + station * 31) % 67 - 31
        if (phase > 91) {
          signal = signal + 81 + (phase * 13 + station * 17) % 61
        }
        if ((station * 47 + installation * 37 + t * 31) % 87 < 3) {
          faults[station] = faults[station] + 1
        } else {
          var smoothed int32 = (filtered[station] * 3 + signal) / 4
          filtered[station] = smoothed
          var state int32 = state_at[station]
          var goal_state int32 = state
          var center int32 = calibration[station]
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
            var timer int32 = persistence[station] + 1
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

func main() {}
