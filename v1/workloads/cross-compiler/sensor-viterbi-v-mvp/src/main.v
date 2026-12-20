module main

__global (
    previous_cost []int
    step_cost []int
    backtrace []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Decodes noisy equipment telemetry using an eight-state hidden Markov model and full Viterbi traceback.
@[export: 'benchmark']
fn benchmark() int {
    if previous_cost.len == 0 {
        previous_cost = []int{len: 8, init: 0}
    }
    if step_cost.len == 0 {
        step_cost = []int{len: 8, init: 0}
    }
    if backtrace.len == 0 {
        backtrace = []int{len: 12288, init: 0}
    }
  mut digest := 17
  mut session := 0
  for session < 16 {
    mut state := 0
    for state < 8 {
      previous_cost[state] = ((state + session) % 8) * 17
      state = state + 1
    }
    mut tick := 0
    for tick < 1536 {
      mut hidden := (tick / 21 + session + (tick / 93) * 5) % 8
      mut observed := (hidden * 13 + 5 + (tick * 19 + session * 7) % 11) % 37
      if tick % 19 < 3 {
        observed = (tick * 31 + session * 13) % 37
      }
      state = 0
      for state < 8 {
        mut emission := observed - (state * 13 + 10) % 37
        mut choice := 0
        mut best := 10000000
        mut prior := 0
        for prior < 8 {
          mut change := (8 + state - prior) % 8
          mut cost := previous_cost[prior] + change * change + 3
          if change == 7 {
            cost = previous_cost[prior] + 6
          }
          if cost < best {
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
      for state < 8 {
        previous_cost[state] = step_cost[state]
        state = state + 1
      }
      tick = tick + 1
    }
    mut best_state := 0
    state = 1
    for state < 8 {
      if previous_cost[state] < previous_cost[best_state] {
        best_state = state
      }
      state = state + 1
    }
    digest = mix(digest, previous_cost[best_state])
    for tick > 0 {
      tick = tick - 1
      digest = mix(digest, best_state)
      best_state = backtrace[tick * 8 + best_state]
    }
    session = session + 1
  }
  return digest
}
