module workload;
extern(C) void glorp_bulk_fill(void* dst, int value, size_t len);
extern(C) void glorp_bulk_copy(void* dst, const(void)* source, size_t len);

// Fold benchmark outputs in the same order as the independent model.
private int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Classifies sampled equipment alarms with filtered readings, asymmetric thresholds and persistence timers.
private int[64] calibration;
private int[64] filtered;
private int[64] state_at;
private int[64] persistence;
private int[64] faults;
extern(C) int benchmark() {
  int digest = 17;
  int installation = 0;
  while (installation < 28) {
    glorp_bulk_fill(&state_at[0], 0, cast(size_t)(64 * 4));
    glorp_bulk_fill(&persistence[0], 0, cast(size_t)(64 * 4));
    glorp_bulk_fill(&faults[0], 0, cast(size_t)(64 * 4));
    int station = 0;
    while (station < 64) {
      calibration[station] = 100 + (station * 97 + installation * 71) % 281;
      filtered[station] = calibration[station];
      station = station + 1;
    }
    int t = 0;
    while (t < 768) {
      station = 0;
      while (station < 64) {
        int phase = (t * 17 + station * 31 + installation * 71) % 157;
        int signal = calibration[station] + (t * 71 + (t / 27) * 19 + station * 31) % 67 - 31;
        if (phase > 91) {
          signal = signal + 81 + (phase * 13 + station * 17) % 61;
        }
        if ((station * 47 + installation * 37 + t * 31) % 87 < 3) {
          faults[station] = faults[station] + 1;
        } else {
          int smoothed = (filtered[station] * 3 + signal) / 4;
          filtered[station] = smoothed;
          int state = state_at[station];
          int goal_state = state;
          int center = calibration[station];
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
            int timer = persistence[station] + 1;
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
