var x_values: [768]i32 = @splat(0);
var y_values: [768]i32 = @splat(0);
var bucket_head: [1024]i32 = @splat(0);
var bucket_next: [769]i32 = @splat(0);
var hull_stack: [1536]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&bucket_head, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Constructs convex parcel boundaries using an integer monotone-chain hull over bucket-sorted survey points.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var parcel: i32 = 0;
  while (parcel < 26) {
    resetWorkingSet();
    var x: i32 = 1024;
    var point: i32 = 1;
    while (point <= 768) {
      x = @rem(((point * 89) + (parcel * 31)), 1024);
      bucket_next[@intCast(point)] = bucket_head[@intCast(x)];
      bucket_head[@intCast(x)] = point;
      point = point + 1;
    }
    x = 0;
    point = 0;
    while (x < 1024) {
      const candidate: i32 = bucket_head[@intCast(x)];
      if (candidate > 0) {
        x_values[@intCast(point)] = x;
        y_values[@intCast(point)] = @rem((((candidate * 83) + (@divTrunc(candidate, 17) * 59)) + (parcel * 23)), 1024);
        point = point + 1;
      }
      x = x + 1;
    }
    var used: i32 = 0;
    var pass_id: i32 = 0;
    while (pass_id < 2) {
      var c: i32 = 0;
      const threshold: i32 = used;
      while (c < point) {
        var i: i32 = c;
        if (pass_id > 0) {
          i = (point - c) - 1;
        }
        var dropping: i32 = 1;
        while ((used >= (threshold + 2) and dropping > 0)) {
          const a: i32 = hull_stack[@intCast((used - 2))];
          const b: i32 = hull_stack[@intCast((used - 1))];
          const turn: i32 = ((x_values[@intCast(b)] - x_values[@intCast(a)]) * (y_values[@intCast(i)] - y_values[@intCast(a)])) - ((y_values[@intCast(b)] - y_values[@intCast(a)]) * (x_values[@intCast(i)] - x_values[@intCast(a)]));
          if (turn <= 0) {
            used = used - 1;
          } else {
            dropping = 0;
          }
        }
        hull_stack[@intCast(used)] = i;
        used = used + 1;
        c = c + 1;
      }
      used = used - 1;
      pass_id = pass_id + 1;
    }
    var i: i32 = 0;
    var area2: i32 = 0;
    while (i < used) {
      const current: i32 = hull_stack[@intCast(i)];
      const successor: i32 = hull_stack[@intCast(@rem((i + 1), used))];
      area2 = (area2 + (x_values[@intCast(current)] * y_values[@intCast(successor)])) - (y_values[@intCast(current)] * x_values[@intCast(successor)]);
      i = i + 1;
    }
    digest = mix(digest, used);
    digest = mix(digest, area2);
    parcel = parcel + 1;
  }
  return digest;
}
