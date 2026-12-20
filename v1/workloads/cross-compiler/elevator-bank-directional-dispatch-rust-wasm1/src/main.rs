#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut FLOOR_AT: [i32; 12] = [0; 12];
static mut READY_AT: [i32; 12] = [0; 12];
static mut TRIP_UP: [i32; 12] = [0; 12];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Assigns pickup calls across an elevator bank using route direction, car readiness and empty-travel costs.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut shift: i32 = 0;
  while shift < 37 {
    let mut car: i32 = 0;
    while car < 12 {
      READY_AT[(car) as usize] = 0;
      TRIP_UP[(car) as usize] = 0;
      car = car + 1;
    }
    car = 0;
    while car < 12 {
      FLOOR_AT[(car) as usize] = ((car * 19) + shift) % 46;
      car = car + 1;
    }
    let mut request: i32 = 0;
    while request < 950 {
      let mut time_slot: i32 = request / 8;
      let mut from_floor: i32 = (((request * 29) + (request / 11)) + (13 * shift)) % 46;
      let mut to_floor: i32 = (((request * 11) + (5 * (request / 7))) + shift) % 46;
      let mut upward: i32 = 0;
      if to_floor > from_floor {
        upward = 1;
      }
      let mut best: i32 = 0;
      let mut minimum: i32 = 1000000;
      let mut best_board: i32 = 0;
      car = 0;
      while car < 12 {
        let mut board: i32 = time_slot;
        if READY_AT[(car) as usize] > board {
          board = READY_AT[(car) as usize];
        }
        let mut travel: i32 = FLOOR_AT[(car) as usize] - from_floor;
        if travel < 0 {
          travel = (-travel);
        }
        board = board + travel;
        let mut cost: i32 = (board * 5) + (travel * 2);
        if TRIP_UP[(car) as usize] != upward {
          cost = cost + 11;
        }
        if cost < minimum {
          minimum = cost;
          best = car;
          best_board = board;
        }
        car = car + 1;
      }
      let mut ride: i32 = to_floor - from_floor;
      if ride < 0 {
        ride = (-ride);
      }
      READY_AT[(best) as usize] = (best_board + ride) + 3;
      FLOOR_AT[(best) as usize] = to_floor;
      TRIP_UP[(best) as usize] = upward;
      digest = mix(digest, ((best_board - time_slot) + (73 * best)));
      request = request + 1;
    }
    shift = shift + 1;
  }
  return digest;
}
