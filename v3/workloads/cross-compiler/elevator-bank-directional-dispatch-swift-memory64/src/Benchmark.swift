private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Assigns pickup calls across an elevator bank using route direction, car readiness and empty-travel costs.
private var floor_at = InlineArray<12, Int32>(repeating: 0)
private var ready_at = InlineArray<12, Int32>(repeating: 0)
private var trip_up = InlineArray<12, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var shift: Int32 = 0
  while (shift < 37) {
    var car: Int32 = 0
    while (car < 12) {
      ready_at[Int(car)] = 0
      trip_up[Int(car)] = 0
      car = car + 1
    }
    car = 0
    while (car < 12) {
      floor_at[Int(car)] = (car * 19 + shift) % 46
      car = car + 1
    }
    var request: Int32 = 0
    while (request < 950) {
      var time_slot: Int32 = request / 8
      var from_floor: Int32 = (request * 29 + request / 11 + 13 * shift) % 46
      var to_floor: Int32 = (request * 11 + 5 * (request / 7) + shift) % 46
      var upward: Int32 = 0
      if (to_floor > from_floor) {
        upward = 1
      }
      var best: Int32 = 0
      var minimum: Int32 = 1000000
      var best_board: Int32 = 0
      car = 0
      while (car < 12) {
        var board: Int32 = time_slot
        if (ready_at[Int(car)] > board) {
          board = ready_at[Int(car)]
        }
        var travel: Int32 = floor_at[Int(car)] - from_floor
        if (travel < 0) {
          travel = -travel
        }
        board = board + travel
        var cost: Int32 = board * 5 + travel * 2
        if (trip_up[Int(car)] != upward) {
          cost = cost + 11
        }
        if (cost < minimum) {
          minimum = cost
          best = car
          best_board = board
        }
        car = car + 1
      }
      var ride: Int32 = to_floor - from_floor
      if (ride < 0) {
        ride = -ride
      }
      ready_at[Int(best)] = best_board + ride + 3
      floor_at[Int(best)] = to_floor
      trip_up[Int(best)] = upward
      digest = mix(digest, best_board - time_slot + 73 * best)
      request = request + 1
    }
    shift = shift + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
