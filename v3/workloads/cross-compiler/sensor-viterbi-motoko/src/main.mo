import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Decodes noisy equipment telemetry using an eight-state hidden Markov model and full Viterbi traceback.
let previous_cost = Prim.Array_init<Int32>(8, 0);
let step_cost = Prim.Array_init<Int32>(8, 0);
let backtrace = Prim.Array_init<Int32>(12288, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var session : Int32 = 0;
  while (session < 16) {
    var state : Int32 = 0;
    while (state < 8) {
      previous_cost[toIndex(state)] := ((state + session) % 8) * 17;
      state := state + 1;
    };
    var tick : Int32 = 0;
    while (tick < 1536) {
      var hidden : Int32 = (tick / 21 + session + (tick / 93) * 5) % 8;
      var observed : Int32 = (hidden * 13 + 5 + (tick * 19 + session * 7) % 11) % 37;
      if (tick % 19 < 3) {
        observed := (tick * 31 + session * 13) % 37;
      };
      state := 0;
      while (state < 8) {
        var emission : Int32 = observed - (state * 13 + 10) % 37;
        var choice : Int32 = 0;
        var best : Int32 = 10000000;
        var prior : Int32 = 0;
        while (prior < 8) {
          var change : Int32 = (8 + state - prior) % 8;
          var cost : Int32 = previous_cost[toIndex(prior)] + change * change + 3;
          if (change == 7) {
            cost := previous_cost[toIndex(prior)] + 6;
          };
          if (cost < best) {
            best := cost;
            choice := prior;
          };
          prior := prior + 1;
        };
        step_cost[toIndex(state)] := best + emission * emission;
        backtrace[toIndex(tick * 8 + state)] := choice;
        state := state + 1;
      };
      state := 0;
      while (state < 8) {
        previous_cost[toIndex(state)] := step_cost[toIndex(state)];
        state := state + 1;
      };
      tick := tick + 1;
    };
    var best_state : Int32 = 0;
    state := 1;
    while (state < 8) {
      if (previous_cost[toIndex(state)] < previous_cost[toIndex(best_state)]) {
        best_state := state;
      };
      state := state + 1;
    };
    digest := mix(digest, previous_cost[toIndex(best_state)]);
    while (tick > 0) {
      tick := tick - 1;
      digest := mix(digest, best_state);
      best_state := backtrace[toIndex(tick * 8 + best_state)];
    };
    session := session + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
