// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Decodes noisy equipment telemetry using an eight-state hidden Markov model and full Viterbi traceback.
///|
pub fn benchmark() -> Int {
  let previous_cost : FixedArray[Int] = FixedArray::make(8, 0)
  let step_cost : FixedArray[Int] = FixedArray::make(8, 0)
  let backtrace : FixedArray[Int] = FixedArray::make(12288, 0)
  let mut digest = 17
  let mut session = 0
  while (session < 16) {
    let mut state = 0
    while (state < 8) {
      previous_cost[state] = ((state + session) % 8) * 17
      state = state + 1
    }
    let mut tick = 0
    while (tick < 1536) {
      let hidden = (tick / 21 + session + (tick / 93) * 5) % 8
      let mut observed = (hidden * 13 + 5 + (tick * 19 + session * 7) % 11) % 37
      if (tick % 19 < 3) {
        observed = (tick * 31 + session * 13) % 37
      }
      state = 0
      while (state < 8) {
        let emission = observed - (state * 13 + 10) % 37
        let mut choice = 0
        let mut best = 10000000
        let mut prior = 0
        while (prior < 8) {
          let change = (8 + state - prior) % 8
          let mut cost = previous_cost[prior] + change * change + 3
          if (change == 7) {
            cost = previous_cost[prior] + 6
          }
          if (cost < best) {
            best = cost
            choice = prior
          }
          prior = prior + 1
        }
        step_cost[state] = best + emission * emission
        backtrace[tick * 8 + state] = choice
        state = state + 1
      }
      state = 0
      while (state < 8) {
        previous_cost[state] = step_cost[state]
        state = state + 1
      }
      tick = tick + 1
    }
    let mut best_state = 0
    state = 1
    while (state < 8) {
      if (previous_cost[state] < previous_cost[best_state]) {
        best_state = state
      }
      state = state + 1
    }
    digest = mix(digest, previous_cost[best_state])
    while (tick > 0) {
      tick = tick - 1
      digest = mix(digest, best_state)
      best_state = backtrace[tick * 8 + best_state]
    }
    session = session + 1
  }
  return digest
}
