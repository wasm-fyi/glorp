var calibration: [64]i32 = @splat(0);
var filtered: [64]i32 = @splat(0);
var state_at: [64]i32 = @splat(0);
var persistence: [64]i32 = @splat(0);
var faults: [64]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Classifies sampled equipment alarms with filtered readings, asymmetric thresholds and persistence timers.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var installation: i32 = 0;
  while (installation < 28) {
    var station: i32 = 0;
    while (station < 64) {
      calibration[@intCast(station)] = 100 + @rem(((station * 97) + (installation * 71)), 281);
      filtered[@intCast(station)] = calibration[@intCast(station)];
      state_at[@intCast(station)] = 0;
      persistence[@intCast(station)] = 0;
      faults[@intCast(station)] = 0;
      station = station + 1;
    }
    var t: i32 = 0;
    while (t < 768) {
      station = 0;
      while (station < 64) {
        const phase: i32 = @rem((((t * 17) + (station * 31)) + (installation * 71)), 157);
        var signal: i32 = (calibration[@intCast(station)] + @rem((((t * 71) + (@divTrunc(t, 27) * 19)) + (station * 31)), 67)) - 31;
        if (phase > 91) {
          signal = (signal + 81) + @rem(((phase * 13) + (station * 17)), 61);
        }
        if (@rem((((station * 47) + (installation * 37)) + (t * 31)), 87) < 3) {
          faults[@intCast(station)] = faults[@intCast(station)] + 1;
        } else {
          const smoothed: i32 = @divTrunc(((filtered[@intCast(station)] * 3) + signal), 4);
          filtered[@intCast(station)] = smoothed;
          const state: i32 = state_at[@intCast(station)];
          var goal_state: i32 = state;
          const center: i32 = calibration[@intCast(station)];
          if ((state == 0 and smoothed >= (center + 62))) {
            goal_state = 1;
          } else if ((state == 1 and smoothed >= (center + 94))) {
            goal_state = 2;
          } else if ((state == 2 and smoothed < (center + 75))) {
            goal_state = 1;
          } else if ((state == 1 and smoothed < (center + 45))) {
            goal_state = 0;
          }
          if (state != goal_state) {
            const timer: i32 = persistence[@intCast(station)] + 1;
            persistence[@intCast(station)] = timer;
            if (timer >= (2 + @rem(station, 5))) {
              state_at[@intCast(station)] = goal_state;
              persistence[@intCast(station)] = 0;
              digest = mix(digest, (((192 * t) + (3 * station)) + goal_state));
            }
          } else {
            persistence[@intCast(station)] = 0;
          }
        }
        station = station + 1;
      }
      t = t + 1;
    }
    station = 0;
    while (station < 64) {
      digest = mix(digest, faults[@intCast(station)]);
      digest = mix(digest, filtered[@intCast(station)]);
      station = station + 1;
    }
    installation = installation + 1;
  }
  return digest;
}
