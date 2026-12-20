import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Counts intersecting service zones in building plans with bucketed start events and an active box set.
let head_at = Prim.Array_init<Int32>(256, 0);
let next_box = Prim.Array_init<Int32>(1025, 0);
let right_edge = Prim.Array_init<Int32>(1025, 0);
let top_edge = Prim.Array_init<Int32>(1025, 0);
let bottom_edge = Prim.Array_init<Int32>(1025, 0);
let active_box = Prim.Array_init<Int32>(1025, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var floor_id : Int32 = 0;
  while (floor_id < 24) {
    var x : Int32 = 0;
    while (x < 256) {
      head_at[toIndex(x)] := 0;
      x := x + 1;
    };
    var box : Int32 = 1;
    while (box <= 1024) {
      x := ((box * 37 + floor_id * 43) + (box / 13) * 17) % 256;
      var y : Int32 = (box * 79 + floor_id * 11 + (box % 17) * 7) % 512;
      right_edge[toIndex(box)] := x + 2 + (box * 13 + floor_id) % 35;
      bottom_edge[toIndex(box)] := y;
      top_edge[toIndex(box)] := y + 2 + (box * 11 + floor_id * 17) % 50;
      next_box[toIndex(box)] := head_at[toIndex(x)];
      head_at[toIndex(x)] := box;
      box := box + 1;
    };
    var active_count : Int32 = 0;
    x := 0;
    while (x < 256) {
      var old : Int32 = 0;
      var kept : Int32 = 0;
      while (old < active_count) {
        box := active_box[toIndex(old)];
        if (right_edge[toIndex(box)] > x) {
          active_box[toIndex(kept)] := box;
          kept := kept + 1;
        };
        old := old + 1;
      };
      active_count := kept;
      box := head_at[toIndex(x)];
      while (box > 0) {
        var overlaps : Int32 = 0;
        var covered : Int32 = 0;
        var i : Int32 = 0;
        while (i < active_count) {
          var other : Int32 = active_box[toIndex(i)];
          var y_lo : Int32 = bottom_edge[toIndex(box)];
          var y_hi : Int32 = top_edge[toIndex(box)];
          if (bottom_edge[toIndex(other)] > y_lo) {
            y_lo := bottom_edge[toIndex(other)];
          };
          if (top_edge[toIndex(other)] < y_hi) {
            y_hi := top_edge[toIndex(other)];
          };
          if (y_lo < y_hi) {
            overlaps := overlaps + 1;
            var right : Int32 = right_edge[toIndex(box)];
            if (right_edge[toIndex(other)] < right) {
              right := right_edge[toIndex(other)];
            };
            covered := covered + (right - x) * (y_hi - y_lo);
          };
          i := i + 1;
        };
        digest := mix(digest, overlaps);
        digest := mix(digest, covered);
        active_box[toIndex(active_count)] := box;
        active_count := active_count + 1;
        box := next_box[toIndex(box)];
      };
      x := x + 1;
    };
    floor_id := floor_id + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
