import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Classifies sampled equipment alarms with filtered readings, asymmetric thresholds and persistence timers.
let calibration = Prim.Array_init<Int32>(64, 0);
let filtered = Prim.Array_init<Int32>(64, 0);
let state_at = Prim.Array_init<Int32>(64, 0);
let persistence = Prim.Array_init<Int32>(64, 0);
let faults = Prim.Array_init<Int32>(64, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var installation : Int32 = 0;
  while (installation < 28) {
    var station : Int32 = 0;
    while (station < 64) {
      calibration[toIndex(station)] := 100 + (station * 97 + installation * 71) % 281;
      filtered[toIndex(station)] := calibration[toIndex(station)];
      state_at[toIndex(station)] := 0;
      persistence[toIndex(station)] := 0;
      faults[toIndex(station)] := 0;
      station := station + 1;
    };
    var t : Int32 = 0;
    while (t < 768) {
      station := 0;
      while (station < 64) {
        var phase : Int32 = (t * 17 + station * 31 + installation * 71) % 157;
        var signal : Int32 = calibration[toIndex(station)] + (t * 71 + (t / 27) * 19 + station * 31) % 67 - 31;
        if (phase > 91) {
          signal := signal + 81 + (phase * 13 + station * 17) % 61;
        };
        if ((station * 47 + installation * 37 + t * 31) % 87 < 3) {
          faults[toIndex(station)] := faults[toIndex(station)] + 1;
        } else {
          var smoothed : Int32 = (filtered[toIndex(station)] * 3 + signal) / 4;
          filtered[toIndex(station)] := smoothed;
          var state : Int32 = state_at[toIndex(station)];
          var goal_state : Int32 = state;
          var center : Int32 = calibration[toIndex(station)];
          if (state == 0 and smoothed >= center + 62) {
            goal_state := 1;
          } else if (state == 1 and smoothed >= center + 94) {
            goal_state := 2;
          } else if (state == 2 and smoothed < center + 75) {
            goal_state := 1;
          } else if (state == 1 and smoothed < center + 45) {
            goal_state := 0;
          };
          if (state != goal_state) {
            var timer : Int32 = persistence[toIndex(station)] + 1;
            persistence[toIndex(station)] := timer;
            if (timer >= 2 + (station % 5)) {
              state_at[toIndex(station)] := goal_state;
              persistence[toIndex(station)] := 0;
              digest := mix(digest, 192 * t + 3 * station + goal_state);
            };
          } else {
            persistence[toIndex(station)] := 0;
          };
        };
        station := station + 1;
      };
      t := t + 1;
    };
    station := 0;
    while (station < 64) {
      digest := mix(digest, faults[toIndex(station)]);
      digest := mix(digest, filtered[toIndex(station)]);
      station := station + 1;
    };
    installation := installation + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
