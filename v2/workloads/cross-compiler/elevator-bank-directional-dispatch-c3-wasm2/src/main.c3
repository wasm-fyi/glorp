module main;
extern fn void reset_buffer(void* destination, usz length);

int[12] floor_at;
int[12] ready_at;
int[12] trip_up;

// Fold benchmark outputs in the same order as the independent model.
fn int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}
// Assigns pickup calls across an elevator bank using route direction, car readiness and empty-travel costs.
fn int benchmark() @export("benchmark") {
  int digest = 17;
  int shift = 0;
  while (shift < 37) {
    reset_buffer(&ready_at, 48);
    reset_buffer(&trip_up, 48);
    int car = 0;
    car = 0;
    while (car < 12) {
      floor_at[car] = (car * 19 + shift) % 46;
      car = car + 1;
    }
    int request = 0;
    while (request < 950) {
      int time_slot = request / 8;
      int from_floor = (request * 29 + request / 11 + 13 * shift) % 46;
      int to_floor = (request * 11 + 5 * (request / 7) + shift) % 46;
      int upward = 0;
      if (to_floor > from_floor) {
        upward = 1;
      }
      int best = 0;
      int minimum = 1000000;
      int best_board = 0;
      car = 0;
      while (car < 12) {
        int board = time_slot;
        if (ready_at[car] > board) {
          board = ready_at[car];
        }
        int travel = floor_at[car] - from_floor;
        if (travel < 0) {
          travel = -travel;
        }
        board = board + travel;
        int cost = board * 5 + travel * 2;
        if (trip_up[car] != upward) {
          cost = cost + 11;
        }
        if (cost < minimum) {
          minimum = cost;
          best = car;
          best_board = board;
        }
        car = car + 1;
      }
      int ride = to_floor - from_floor;
      if (ride < 0) {
        ride = -ride;
      }
      ready_at[best] = best_board + ride + 3;
      floor_at[best] = to_floor;
      trip_up[best] = upward;
      digest = mix(digest, best_board - time_slot + 73 * best);
      request = request + 1;
    }
    shift = shift + 1;
  }
  return digest;
}
