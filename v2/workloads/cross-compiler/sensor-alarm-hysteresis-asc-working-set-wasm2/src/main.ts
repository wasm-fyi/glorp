// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Classifies sampled equipment alarms with filtered readings, asymmetric thresholds and persistence timers.
const calibration = new StaticArray<i32>(64);
const filtered = new StaticArray<i32>(64);
const state_at = new StaticArray<i32>(64);
const persistence = new StaticArray<i32>(64);
const faults = new StaticArray<i32>(64);
export function benchmark(): i32 {
  let digest = 17;
  let installation = 0;
  while (installation < 28) {
    memory.fill(changetype<usize>(state_at), 0, 64 * 4);
    memory.fill(changetype<usize>(persistence), 0, 64 * 4);
    memory.fill(changetype<usize>(faults), 0, 64 * 4);
    let station = 0;
    while (station < 64) {
      calibration[station] = 100 + (station * 97 + installation * 71) % 281;
      filtered[station] = calibration[station];
      station = station + 1;
    }
    let t = 0;
    while (t < 768) {
      station = 0;
      while (station < 64) {
        let phase = (t * 17 + station * 31 + installation * 71) % 157;
        let signal = calibration[station] + (t * 71 + (t / 27) * 19 + station * 31) % 67 - 31;
        if (phase > 91) {
          signal = signal + 81 + (phase * 13 + station * 17) % 61;
        }
        if ((station * 47 + installation * 37 + t * 31) % 87 < 3) {
          faults[station] = faults[station] + 1;
        } else {
          let smoothed = (filtered[station] * 3 + signal) / 4;
          filtered[station] = smoothed;
          let state = state_at[station];
          let goal_state = state;
          let center = calibration[station];
          if (state == 0 && smoothed >= center + 62) {
            goal_state = 1;
          } else if (state == 1 && smoothed >= center + 94) {
            goal_state = 2;
          } else if (state == 2 && smoothed < center + 75) {
            goal_state = 1;
          } else if (state == 1 && smoothed < center + 45) {
            goal_state = 0;
          }
          if (state != goal_state) {
            let timer = persistence[station] + 1;
            persistence[station] = timer;
            if (timer >= 2 + (station % 5)) {
              state_at[station] = goal_state;
              persistence[station] = 0;
              digest = mix(digest, 192 * t + 3 * station + goal_state);
            }
          } else {
            persistence[station] = 0;
          }
        }
        station = station + 1;
      }
      t = t + 1;
    }
    station = 0;
    while (station < 64) {
      digest = mix(digest, faults[station]);
      digest = mix(digest, filtered[station]);
      station = station + 1;
    }
    installation = installation + 1;
  }
  return digest;
}
