import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Builds warehouse picking tours using nearest-neighbor seeding and bounded first-improvement two-opt.
let coordinates_x = Prim.Array_init<Int32>(88, 0);
let coordinates_y = Prim.Array_init<Int32>(88, 0);
let distance_map = Prim.Array_init<Int32>(7744, 0);
let order_ids = Prim.Array_init<Int32>(88, 0);
let picked = Prim.Array_init<Int32>(88, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var wave : Int32 = 0;
  while (wave < 18) {
    var item : Int32 = 0;
    while (item < 88) {
      coordinates_x[toIndex(item)] := (item * 31 + (item / 9) * 71 + wave * 17) % 171;
      coordinates_y[toIndex(item)] := (item * 19 + (item / 11) * 97 + wave * 31) % 147;
      picked[toIndex(item)] := 0;
      item := item + 1;
    };
    item := 0;
    while (item < 88) {
      var other : Int32 = 0;
      while (other < 88) {
        var dx : Int32 = coordinates_x[toIndex(item)] - coordinates_x[toIndex(other)];
        var dy : Int32 = coordinates_y[toIndex(item)] - coordinates_y[toIndex(other)];
        if (dx < 0) {
          dx := 0 - dx;
        };
        if (dy < 0) {
          dy := 0 - dy;
        };
        distance_map[toIndex(item * 88 + other)] := dx + dy;
        other := other + 1;
      };
      item := item + 1;
    };
    var current : Int32 = 0;
    order_ids[toIndex(0)] := current;
    picked[toIndex(current)] := 1;
    var pos : Int32 = 1;
    while (pos < 88) {
      var selected : Int32 = 0;
      var best : Int32 = 1000;
      item := 0;
      while (item < 88) {
        var distance : Int32 = distance_map[toIndex(current * 88 + item)];
        if (picked[toIndex(item)] == 0 and distance < best) {
          selected := item;
          best := distance;
        };
        item := item + 1;
      };
      order_ids[toIndex(pos)] := selected;
      picked[toIndex(selected)] := 1;
      current := selected;
      pos := pos + 1;
    };
    var iteration : Int32 = 0;
    var improving : Int32 = 1;
    while (iteration < 64 and improving > 0) {
      improving := 0;
      var left : Int32 = 0;
      while (left < 86 and improving == 0) {
        var a : Int32 = order_ids[toIndex(left)];
        var b : Int32 = order_ids[toIndex(left + 1)];
        var right : Int32 = left + 2;
        while (right < 88 and improving == 0) {
          var c : Int32 = order_ids[toIndex(right)];
          var d : Int32 = order_ids[toIndex((right + 1) % 88)];
          var old_cost : Int32 = distance_map[toIndex(a * 88 + b)] + distance_map[toIndex(c * 88 + d)];
          var new_cost : Int32 = distance_map[toIndex(a * 88 + c)] + distance_map[toIndex(b * 88 + d)];
          if (new_cost < old_cost) {
            var lo : Int32 = left + 1;
            var hi : Int32 = right;
            while (lo < hi) {
              var swap : Int32 = order_ids[toIndex(lo)];
              order_ids[toIndex(lo)] := order_ids[toIndex(hi)];
              order_ids[toIndex(hi)] := swap;
              lo := lo + 1;
              hi := hi - 1;
            };
            improving := 1;
          };
          right := right + 1;
        };
        left := left + 1;
      };
      iteration := iteration + 1;
    };
    pos := 0;
    var total : Int32 = 0;
    while (pos < 88) {
      var a : Int32 = order_ids[toIndex(pos)];
      var b : Int32 = order_ids[toIndex((pos + 1) % 88)];
      total := total + distance_map[toIndex(a * 88 + b)];
      digest := mix(digest, a);
      pos := pos + 1;
    };
    digest := mix(digest, total);
    wave := wave + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
