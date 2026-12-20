var coordinates_x: [88]i32 = @splat(0);
var coordinates_y: [88]i32 = @splat(0);
var distance_map: [7744]i32 = @splat(0);
var order_ids: [88]i32 = @splat(0);
var picked: [88]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Builds warehouse picking tours using nearest-neighbor seeding and bounded first-improvement two-opt.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var wave: i32 = 0;
  while (wave < 18) {
    var item: i32 = 0;
    while (item < 88) {
      coordinates_x[@intCast(item)] = @rem((((item * 31) + (@divTrunc(item, 9) * 71)) + (wave * 17)), 171);
      coordinates_y[@intCast(item)] = @rem((((item * 19) + (@divTrunc(item, 11) * 97)) + (wave * 31)), 147);
      picked[@intCast(item)] = 0;
      item = item + 1;
    }
    item = 0;
    while (item < 88) {
      var other: i32 = 0;
      while (other < 88) {
        var dx: i32 = coordinates_x[@intCast(item)] - coordinates_x[@intCast(other)];
        var dy: i32 = coordinates_y[@intCast(item)] - coordinates_y[@intCast(other)];
        if (dx < 0) {
          dx = 0 - dx;
        }
        if (dy < 0) {
          dy = 0 - dy;
        }
        distance_map[@intCast(((item * 88) + other))] = dx + dy;
        other = other + 1;
      }
      item = item + 1;
    }
    var current: i32 = 0;
    order_ids[@intCast(0)] = current;
    picked[@intCast(current)] = 1;
    var pos: i32 = 1;
    while (pos < 88) {
      var selected: i32 = 0;
      var best: i32 = 1000;
      item = 0;
      while (item < 88) {
        const distance: i32 = distance_map[@intCast(((current * 88) + item))];
        if ((picked[@intCast(item)] == 0 and distance < best)) {
          selected = item;
          best = distance;
        }
        item = item + 1;
      }
      order_ids[@intCast(pos)] = selected;
      picked[@intCast(selected)] = 1;
      current = selected;
      pos = pos + 1;
    }
    var iteration: i32 = 0;
    var improving: i32 = 1;
    while ((iteration < 64 and improving > 0)) {
      improving = 0;
      var left: i32 = 0;
      while ((left < 86 and improving == 0)) {
        const a: i32 = order_ids[@intCast(left)];
        const b: i32 = order_ids[@intCast((left + 1))];
        var right: i32 = left + 2;
        while ((right < 88 and improving == 0)) {
          const c: i32 = order_ids[@intCast(right)];
          const d: i32 = order_ids[@intCast(@rem((right + 1), 88))];
          const old_cost: i32 = distance_map[@intCast(((a * 88) + b))] + distance_map[@intCast(((c * 88) + d))];
          const new_cost: i32 = distance_map[@intCast(((a * 88) + c))] + distance_map[@intCast(((b * 88) + d))];
          if (new_cost < old_cost) {
            var lo: i32 = left + 1;
            var hi: i32 = right;
            while (lo < hi) {
              const swap: i32 = order_ids[@intCast(lo)];
              order_ids[@intCast(lo)] = order_ids[@intCast(hi)];
              order_ids[@intCast(hi)] = swap;
              lo = lo + 1;
              hi = hi - 1;
            }
            improving = 1;
          }
          right = right + 1;
        }
        left = left + 1;
      }
      iteration = iteration + 1;
    }
    pos = 0;
    var total: i32 = 0;
    while (pos < 88) {
      const a: i32 = order_ids[@intCast(pos)];
      const b: i32 = order_ids[@intCast(@rem((pos + 1), 88))];
      total = total + distance_map[@intCast(((a * 88) + b))];
      digest = mix(digest, a);
      pos = pos + 1;
    }
    digest = mix(digest, total);
    wave = wave + 1;
  }
  return digest;
}
