import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Constructs convex parcel boundaries using an integer monotone-chain hull over bucket-sorted survey points.
let x_values = Prim.Array_init<Int32>(768, 0);
let y_values = Prim.Array_init<Int32>(768, 0);
let bucket_head = Prim.Array_init<Int32>(1024, 0);
let bucket_next = Prim.Array_init<Int32>(769, 0);
let hull_stack = Prim.Array_init<Int32>(1536, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var parcel : Int32 = 0;
  while (parcel < 26) {
    var x : Int32 = 0;
    while (x < 1024) {
      bucket_head[toIndex(x)] := 0;
      x := x + 1;
    };
    var point : Int32 = 1;
    while (point <= 768) {
      x := (point * 89 + parcel * 31) % 1024;
      bucket_next[toIndex(point)] := bucket_head[toIndex(x)];
      bucket_head[toIndex(x)] := point;
      point := point + 1;
    };
    x := 0;
    point := 0;
    while (x < 1024) {
      var candidate : Int32 = bucket_head[toIndex(x)];
      if (candidate > 0) {
        x_values[toIndex(point)] := x;
        y_values[toIndex(point)] := (candidate * 83 + (candidate / 17) * 59 + parcel * 23) % 1024;
        point := point + 1;
      };
      x := x + 1;
    };
    var used : Int32 = 0;
    var pass_id : Int32 = 0;
    while (pass_id < 2) {
      var c : Int32 = 0;
      var threshold : Int32 = used;
      while (c < point) {
        var i : Int32 = c;
        if (pass_id > 0) {
          i := point - c - 1;
        };
        var dropping : Int32 = 1;
        while (used >= threshold + 2 and dropping > 0) {
          var a : Int32 = hull_stack[toIndex(used - 2)];
          var b : Int32 = hull_stack[toIndex(used - 1)];
          var turn : Int32 = (x_values[toIndex(b)] - x_values[toIndex(a)]) * (y_values[toIndex(i)] - y_values[toIndex(a)]) - (y_values[toIndex(b)] - y_values[toIndex(a)]) * (x_values[toIndex(i)] - x_values[toIndex(a)]);
          if (turn <= 0) {
            used := used - 1;
          } else {
            dropping := 0;
          };
        };
        hull_stack[toIndex(used)] := i;
        used := used + 1;
        c := c + 1;
      };
      used := used - 1;
      pass_id := pass_id + 1;
    };
    var i : Int32 = 0;
    var area2 : Int32 = 0;
    while (i < used) {
      var current : Int32 = hull_stack[toIndex(i)];
      var successor : Int32 = hull_stack[toIndex((i + 1) % used)];
      area2 := area2 + x_values[toIndex(current)] * y_values[toIndex(successor)] - y_values[toIndex(current)] * x_values[toIndex(successor)];
      i := i + 1;
    };
    digest := mix(digest, used);
    digest := mix(digest, area2);
    parcel := parcel + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
