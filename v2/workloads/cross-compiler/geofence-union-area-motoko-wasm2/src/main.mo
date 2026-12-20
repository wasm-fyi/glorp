import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Sweeps geofence rectangles to compute union area and boundary length over a raster coordinate domain.
let change_head = Prim.Array_init<Int32>(257, 0);
let event_next = Prim.Array_init<Int32>(1025, 0);
let event_lower = Prim.Array_init<Int32>(1025, 0);
let event_upper = Prim.Array_init<Int32>(1025, 0);
let coverage_units = Prim.Array_init<Int32>(192, 0);
let previous_mask = Prim.Array_init<Int32>(192, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var zone : Int32 = 0;
  while (zone < 30) {
    var x : Int32 = 0;
    while (x <= 256) {
      change_head[toIndex(x)] := 0;
      x := x + 1;
    };
    var y : Int32 = 0;
    while (y < 192) {
      coverage_units[toIndex(y)] := 0;
      previous_mask[toIndex(y)] := 0;
      y := y + 1;
    };
    var item : Int32 = 0;
    while (item < 512) {
      var left : Int32 = (item * 73 + (item / 17) * 47 + zone * 37) % 256;
      var lower : Int32 = (item * 31 + (item / 19) * 13 + zone * 71) % 192;
      var right : Int32 = left + 1 + (item * 19 + zone * 17) % 27;
      var upper : Int32 = lower + 1 + (item * 83 + zone * 41) % 19;
      if (right > 256) {
        right := 256;
      };
      if (upper > 192) {
        upper := 192;
      };
      var opening : Int32 = item * 2 + 1;
      var closing : Int32 = opening + 1;
      event_next[toIndex(opening)] := change_head[toIndex(left)];
      event_lower[toIndex(opening)] := lower;
      event_upper[toIndex(opening)] := upper;
      change_head[toIndex(left)] := opening;
      event_next[toIndex(closing)] := change_head[toIndex(right)];
      event_lower[toIndex(closing)] := lower;
      event_upper[toIndex(closing)] := upper;
      change_head[toIndex(right)] := closing;
      item := item + 1;
    };
    var area : Int32 = 0;
    var perimeter : Int32 = 0;
    x := 0;
    while (x <= 256) {
      var event_id : Int32 = change_head[toIndex(x)];
      while (event_id > 0) {
        y := event_lower[toIndex(event_id)];
        var upper : Int32 = event_upper[toIndex(event_id)];
        var direction : Int32 = 1;
        if (event_id % 2 == 0) {
          direction := -1;
        };
        while (y < upper) {
          coverage_units[toIndex(y)] := coverage_units[toIndex(y)] + direction;
          y := y + 1;
        };
        event_id := event_next[toIndex(event_id)];
      };
      y := 0;
      var below : Int32 = 0;
      while (y < 192) {
        var state : Int32 = 0;
        if (coverage_units[toIndex(y)] > 0) {
          state := 1;
        };
        if (state != below) {
          perimeter := perimeter + 1;
        };
        if (state != previous_mask[toIndex(y)]) {
          perimeter := perimeter + 1;
        };
        previous_mask[toIndex(y)] := state;
        below := state;
        area := area + state;
        y := y + 1;
      };
      perimeter := perimeter + below;
      x := x + 1;
    };
    digest := mix(digest, area);
    digest := mix(digest, perimeter);
    zone := zone + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
