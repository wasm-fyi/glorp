@file:OptIn(kotlin.wasm.ExperimentalWasmInterop::class)

// Fold benchmark outputs in the same order as the independent model.
private fun mix(digest: Int, value: Int): Int {
  return (digest * 31 + value) % 16777213
}

// Decodes noisy equipment telemetry using an eight-state hidden Markov model and full Viterbi traceback.
private val previous_cost = IntArray(8)
private val step_cost = IntArray(8)
private val backtrace = IntArray(12288)
@kotlin.wasm.WasmExport
fun benchmark(): Int {
  var digest = 17
  var session = 0
  while (session < 16) {
    var state = 0
    while (state < 8) {
      previous_cost[state] = ((state + session) % 8) * 17
      state = state + 1
    }
    var tick = 0
    while (tick < 1536) {
      var hidden = (tick / 21 + session + (tick / 93) * 5) % 8
      var observed = (hidden * 13 + 5 + (tick * 19 + session * 7) % 11) % 37
      if (tick % 19 < 3) {
        observed = (tick * 31 + session * 13) % 37
      }
      state = 0
      while (state < 8) {
        var emission = observed - (state * 13 + 10) % 37
        var choice = 0
        var best = 10000000
        var prior = 0
        while (prior < 8) {
          var change = (8 + state - prior) % 8
          var cost = previous_cost[prior] + change * change + 3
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
    var best_state = 0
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
