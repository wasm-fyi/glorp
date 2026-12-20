package main

var previous_cost [8]int32
var step_cost [8]int32
var backtrace [12288]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Decodes noisy equipment telemetry using an eight-state hidden Markov model and full Viterbi traceback.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var session int32 = 0
  for (session < 16) {
    var state int32 = 0
    for (state < 8) {
      previous_cost[state] = ((state + session) % 8) * 17
      state = state + 1
    }
    var tick int32 = 0
    for (tick < 1536) {
      var hidden int32 = (tick / 21 + session + (tick / 93) * 5) % 8
      var observed int32 = (hidden * 13 + 5 + (tick * 19 + session * 7) % 11) % 37
      if (tick % 19 < 3) {
        observed = (tick * 31 + session * 13) % 37
      }
      state = 0
      for (state < 8) {
        var emission int32 = observed - (state * 13 + 10) % 37
        var choice int32 = 0
        var best int32 = 10000000
        var prior int32 = 0
        for (prior < 8) {
          var change int32 = (8 + state - prior) % 8
          var cost int32 = previous_cost[prior] + change * change + 3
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
      for (state < 8) {
        previous_cost[state] = step_cost[state]
        state = state + 1
      }
      tick = tick + 1
    }
    var best_state int32 = 0
    state = 1
    for (state < 8) {
      if (previous_cost[state] < previous_cost[best_state]) {
        best_state = state
      }
      state = state + 1
    }
    digest = mix(digest, previous_cost[best_state])
    for (tick > 0) {
      tick = tick - 1
      digest = mix(digest, best_state)
      best_state = backtrace[tick * 8 + best_state]
    }
    session = session + 1
  }
  return digest
}

func main() {}
