proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var previous_cost: array[8, int32]
var step_cost: array[8, int32]
var backtrace: array[12288, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Decodes noisy equipment telemetry using an eight-state hidden Markov model and full Viterbi traceback.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var session: int32 = 0
  while (session < 16):
    var state: int32 = 0
    while (state < 8):
      previous_cost[state] = ((state + session) mod 8) * 17
      state = state + 1
    var tick: int32 = 0
    while (tick < 1536):
      var hidden: int32 = (tick div 21 + session + (tick div 93) * 5) mod 8
      var observed: int32 = (hidden * 13 + 5 + (tick * 19 + session * 7) mod 11) mod 37
      if (tick mod 19 < 3):
        observed = (tick * 31 + session * 13) mod 37
      state = 0
      while (state < 8):
        var emission: int32 = observed - (state * 13 + 10) mod 37
        var choice: int32 = 0
        var best: int32 = 10000000
        var prior: int32 = 0
        while (prior < 8):
          var change: int32 = (8 + state - prior) mod 8
          var cost: int32 = previous_cost[prior] + change * change + 3
          if (change == 7):
            cost = previous_cost[prior] + 6
          if (cost < best):
            best = cost
            choice = prior
          prior = prior + 1
        step_cost[state] = best + emission * emission
        backtrace[tick * 8 + state] = choice
        state = state + 1
      glorpBulkCopy(addr previous_cost[0], addr step_cost[0], csize_t(8 * 4))
      state = 8
      tick = tick + 1
    var best_state: int32 = 0
    state = 1
    while (state < 8):
      if (previous_cost[state] < previous_cost[best_state]):
        best_state = state
      state = state + 1
    digest = mix(digest, previous_cost[best_state])
    while (tick > 0):
      tick = tick - 1
      digest = mix(digest, best_state)
      best_state = backtrace[tick * 8 + best_state]
    session = session + 1
  return digest
