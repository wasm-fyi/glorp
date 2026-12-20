// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Assigns pickup calls across an elevator bank using route direction, car readiness and empty-travel costs.
///|
pub fn benchmark() -> Int {
  let floor_at : FixedArray[Int] = FixedArray::make(12, 0)
  let ready_at : FixedArray[Int] = FixedArray::make(12, 0)
  let trip_up : FixedArray[Int] = FixedArray::make(12, 0)
  let mut digest = 17
  let mut shift = 0
  while (shift < 37) {
    let mut car = 0
    while (car < 12) {
      ready_at[car] = 0
      trip_up[car] = 0
      car = car + 1
    }
    car = 0
    while (car < 12) {
      floor_at[car] = (car * 19 + shift) % 46
      car = car + 1
    }
    let mut request = 0
    while (request < 950) {
      let time_slot = request / 8
      let from_floor = (request * 29 + request / 11 + 13 * shift) % 46
      let to_floor = (request * 11 + 5 * (request / 7) + shift) % 46
      let mut upward = 0
      if (to_floor > from_floor) {
        upward = 1
      }
      let mut best = 0
      let mut minimum = 1000000
      let mut best_board = 0
      car = 0
      while (car < 12) {
        let mut board = time_slot
        if (ready_at[car] > board) {
          board = ready_at[car]
        }
        let mut travel = floor_at[car] - from_floor
        if (travel < 0) {
          travel = -travel
        }
        board = board + travel
        let mut cost = board * 5 + travel * 2
        if (trip_up[car] != upward) {
          cost = cost + 11
        }
        if (cost < minimum) {
          minimum = cost
          best = car
          best_board = board
        }
        car = car + 1
      }
      let mut ride = to_floor - from_floor
      if (ride < 0) {
        ride = -ride
      }
      ready_at[best] = best_board + ride + 3
      floor_at[best] = to_floor
      trip_up[best] = upward
      digest = mix(digest, best_board - time_slot + 73 * best)
      request = request + 1
    }
    shift = shift + 1
  }
  return digest
}
