var previous_cost: [8]i32 = @splat(0);
var step_cost: [8]i32 = @splat(0);
var backtrace: [12288]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Decodes noisy equipment telemetry using an eight-state hidden Markov model and full Viterbi traceback.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var session: i32 = 0;
  while (session < 16) {
    var state: i32 = 0;
    while (state < 8) {
      previous_cost[@intCast(state)] = @rem((state + session), 8) * 17;
      state = state + 1;
    }
    var tick: i32 = 0;
    while (tick < 1536) {
      const hidden: i32 = @rem(((@divTrunc(tick, 21) + session) + (@divTrunc(tick, 93) * 5)), 8);
      var observed: i32 = @rem((((hidden * 13) + 5) + @rem(((tick * 19) + (session * 7)), 11)), 37);
      if (@rem(tick, 19) < 3) {
        observed = @rem(((tick * 31) + (session * 13)), 37);
      }
      state = 0;
      while (state < 8) {
        const emission: i32 = observed - @rem(((state * 13) + 10), 37);
        var choice: i32 = 0;
        var best: i32 = 10000000;
        var prior: i32 = 0;
        while (prior < 8) {
          const change: i32 = @rem(((8 + state) - prior), 8);
          var cost: i32 = (previous_cost[@intCast(prior)] + (change * change)) + 3;
          if (change == 7) {
            cost = previous_cost[@intCast(prior)] + 6;
          }
          if (cost < best) {
            best = cost;
            choice = prior;
          }
          prior = prior + 1;
        }
        step_cost[@intCast(state)] = best + (emission * emission);
        backtrace[@intCast(((tick * 8) + state))] = choice;
        state = state + 1;
      }
      state = 0;
      while (state < 8) {
        previous_cost[@intCast(state)] = step_cost[@intCast(state)];
        state = state + 1;
      }
      tick = tick + 1;
    }
    var best_state: i32 = 0;
    state = 1;
    while (state < 8) {
      if (previous_cost[@intCast(state)] < previous_cost[@intCast(best_state)]) {
        best_state = state;
      }
      state = state + 1;
    }
    digest = mix(digest, previous_cost[@intCast(best_state)]);
    while (tick > 0) {
      tick = tick - 1;
      digest = mix(digest, best_state);
      best_state = backtrace[@intCast(((tick * 8) + best_state))];
    }
    session = session + 1;
  }
  return digest;
}
