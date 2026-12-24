function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Assigns pickup calls across an elevator bank using route direction, car readiness and empty-travel costs.
const floor_at = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)
const ready_at = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)
const trip_up = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)

function __workloadChecksum() {
  let digest = 17
  let shift = 0
  while (shift < 37) {
    let car = 0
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
    let request = 0
    while (request < 950) {
      let time_slot = quot(request, 8)
      let from_floor = (request * 29 + quot(request, 11) + 13 * shift) % 46
      let to_floor = (request * 11 + 5 * quot(request, 7) + shift) % 46
      let upward = 0
      if (to_floor > from_floor) {
        upward = 1
      }
      let best = 0
      let minimum = 1000000
      let best_board = 0
      car = 0
      while (car < 12) {
        let board = time_slot
        if (ready_at[car] > board) {
          board = ready_at[car]
        }
        let travel = floor_at[car] - from_floor
        if (travel < 0) {
          travel = -travel
        }
        board = board + travel
        let cost = board * 5 + travel * 2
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
      let ride = to_floor - from_floor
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
