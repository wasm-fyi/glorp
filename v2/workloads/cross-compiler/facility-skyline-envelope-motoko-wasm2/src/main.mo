import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Extracts an industrial floor obstruction skyline using linked interval events and a bounded height multiset.
let head_at = Prim.Array_init<Int32>(513, 0);
let next_event = Prim.Array_init<Int32>(1537, 0);
let height_of = Prim.Array_init<Int32>(1537, 0);
let population = Prim.Array_init<Int32>(257, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var facility : Int32 = 0;
  while (facility < 30) {
    var x : Int32 = 0;
    while (x <= 512) {
      head_at[toIndex(x)] := 0;
      x := x + 1;
    };
    var elevation : Int32 = 0;
    while (elevation <= 256) {
      population[toIndex(elevation)] := 0;
      elevation := elevation + 1;
    };
    var item : Int32 = 0;
    while (item < 768) {
      var left : Int32 = (item * 131 + (item / 29) * 17 + facility * 67) % 512;
      var right : Int32 = left + 2 + (item * 17 + facility * 23) % 57;
      if (right > 512) {
        right := 512;
      };
      elevation := 1 + (item * 31 + (item / 17) * 7 + facility * 43) % 256;
      var open_edge : Int32 = item * 2 + 1;
      var close_edge : Int32 = open_edge + 1;
      next_event[toIndex(open_edge)] := head_at[toIndex(left)];
      height_of[toIndex(open_edge)] := elevation;
      head_at[toIndex(left)] := open_edge;
      next_event[toIndex(close_edge)] := head_at[toIndex(right)];
      height_of[toIndex(close_edge)] := elevation;
      head_at[toIndex(right)] := close_edge;
      item := item + 1;
    };
    x := 0;
    var peak : Int32 = 0;
    var previous : Int32 = 0;
    var filled_area : Int32 = 0;
    while (x <= 512) {
      var event_id : Int32 = head_at[toIndex(x)];
      while (event_id > 0) {
        elevation := height_of[toIndex(event_id)];
        if (event_id % 2 == 1) {
          population[toIndex(elevation)] := population[toIndex(elevation)] + 1;
          if (elevation > peak) {
            peak := elevation;
          };
        } else {
          population[toIndex(elevation)] := population[toIndex(elevation)] - 1;
        };
        event_id := next_event[toIndex(event_id)];
      };
      while (peak > 0 and population[toIndex(peak)] == 0) {
        peak := peak - 1;
      };
      if (peak != previous) {
        digest := mix(digest, x);
        digest := mix(digest, peak);
        previous := peak;
      };
      filled_area := filled_area + peak;
      x := x + 1;
    };
    digest := mix(digest, filled_area);
    facility := facility + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
