var head_at: [256]i32 = @splat(0);
var next_box: [1025]i32 = @splat(0);
var right_edge: [1025]i32 = @splat(0);
var top_edge: [1025]i32 = @splat(0);
var bottom_edge: [1025]i32 = @splat(0);
var active_box: [1025]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&head_at, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Counts intersecting service zones in building plans with bucketed start events and an active box set.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var floor_id: i32 = 0;
  while (floor_id < 24) {
    resetWorkingSet();
    var x: i32 = 256;
    var box: i32 = 1;
    while (box <= 1024) {
      x = @rem((((box * 37) + (floor_id * 43)) + (@divTrunc(box, 13) * 17)), 256);
      const y: i32 = @rem((((box * 79) + (floor_id * 11)) + (@rem(box, 17) * 7)), 512);
      right_edge[@intCast(box)] = (x + 2) + @rem(((box * 13) + floor_id), 35);
      bottom_edge[@intCast(box)] = y;
      top_edge[@intCast(box)] = (y + 2) + @rem(((box * 11) + (floor_id * 17)), 50);
      next_box[@intCast(box)] = head_at[@intCast(x)];
      head_at[@intCast(x)] = box;
      box = box + 1;
    }
    var active_count: i32 = 0;
    x = 0;
    while (x < 256) {
      var old: i32 = 0;
      var kept: i32 = 0;
      while (old < active_count) {
        box = active_box[@intCast(old)];
        if (right_edge[@intCast(box)] > x) {
          active_box[@intCast(kept)] = box;
          kept = kept + 1;
        }
        old = old + 1;
      }
      active_count = kept;
      box = head_at[@intCast(x)];
      while (box > 0) {
        var overlaps: i32 = 0;
        var covered: i32 = 0;
        var i: i32 = 0;
        while (i < active_count) {
          const other: i32 = active_box[@intCast(i)];
          var y_lo: i32 = bottom_edge[@intCast(box)];
          var y_hi: i32 = top_edge[@intCast(box)];
          if (bottom_edge[@intCast(other)] > y_lo) {
            y_lo = bottom_edge[@intCast(other)];
          }
          if (top_edge[@intCast(other)] < y_hi) {
            y_hi = top_edge[@intCast(other)];
          }
          if (y_lo < y_hi) {
            overlaps = overlaps + 1;
            var right: i32 = right_edge[@intCast(box)];
            if (right_edge[@intCast(other)] < right) {
              right = right_edge[@intCast(other)];
            }
            covered = covered + ((right - x) * (y_hi - y_lo));
          }
          i = i + 1;
        }
        digest = mix(digest, overlaps);
        digest = mix(digest, covered);
        active_box[@intCast(active_count)] = box;
        active_count = active_count + 1;
        box = next_box[@intCast(box)];
      }
      x = x + 1;
    }
    floor_id = floor_id + 1;
  }
  return digest;
}
