module main

__global (
    floor_at []int
    ready_at []int
    trip_up []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Assigns pickup calls across an elevator bank using route direction, car readiness and empty-travel costs.
@[export: 'benchmark']
fn benchmark() int {
    if floor_at.len == 0 {
        floor_at = []int{len: 12, init: 0}
    }
    if ready_at.len == 0 {
        ready_at = []int{len: 12, init: 0}
    }
    if trip_up.len == 0 {
        trip_up = []int{len: 12, init: 0}
    }
  mut digest := 17
  mut shift := 0
  for shift < 37 {
    mut car := 0
    for car < 12 {
      ready_at[car] = 0
      trip_up[car] = 0
      car = car + 1
    }
    car = 0
    for car < 12 {
      floor_at[car] = (car * 19 + shift) % 46
      car = car + 1
    }
    mut request := 0
    for request < 950 {
      mut time_slot := request / 8
      mut from_floor := (request * 29 + request / 11 + 13 * shift) % 46
      mut to_floor := (request * 11 + 5 * (request / 7) + shift) % 46
      mut upward := 0
      if to_floor > from_floor {
        upward = 1
      }
      mut best := 0
      mut minimum := 1000000
      mut best_board := 0
      car = 0
      for car < 12 {
        mut board := time_slot
        if ready_at[car] > board {
          board = ready_at[car]
        }
        mut travel := floor_at[car] - from_floor
        if travel < 0 {
          travel = -travel
        }
        board = board + travel
        mut cost := board * 5 + travel * 2
        if trip_up[car] != upward {
          cost = cost + 11
        }
        if cost < minimum {
          minimum = cost
          best = car
          best_board = board
        }
        car = car + 1
      }
      mut ride := to_floor - from_floor
      if ride < 0 {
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
