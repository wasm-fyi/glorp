var delta_x: [288]i32 = @splat(0);
var delta_y: [288]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Estimates camera translation from sparse feature correspondences with bounded-consensus scoring and a robust refinement.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var frame: i32 = 0;
  while (frame < 34) {
    const original_x: i32 = @rem(((frame * 17) + 41), 73) - 36;
    const original_y: i32 = @rem(((frame * 19) + 71), 85) - 42;
    var i: i32 = 0;
    while (i < 288) {
      var nx: i32 = @rem((((i * 37) + (frame * 31)) + (@divTrunc(i, 17) * 19)), 11) - 5;
      var ny: i32 = @rem((((i * 47) + (frame * 43)) + (@divTrunc(i, 19) * 31)), 13) - 6;
      if (@rem(((i * 71) + (frame * 13)), 97) < 27) {
        nx = @rem(((i * 71) + (frame * 13)), 119) - 59;
        ny = @rem(((i * 37) + (frame * 73)), 139) - 69;
      }
      delta_x[@intCast(i)] = original_x + nx;
      delta_y[@intCast(i)] = original_y + ny;
      i = i + 1;
    }
    var trial: i32 = 0;
    var inlier_best: i32 = 0;
    var cost_best: i32 = 10000000;
    var pick_x: i32 = 0;
    var pick_y: i32 = 0;
    while (trial < 80) {
      const candidate: i32 = @rem(((trial * 71) + (frame * 31)), 288);
      const x: i32 = delta_x[@intCast(candidate)];
      const y: i32 = delta_y[@intCast(candidate)];
      var count: i32 = 0;
      var cost: i32 = 0;
      i = 0;
      while (i < 288) {
        const dx: i32 = delta_x[@intCast(i)] - x;
        const dy: i32 = delta_y[@intCast(i)] - y;
        const error_value: i32 = (dx * dx) + (dy * dy);
        if (error_value <= 113) {
          count = count + 1;
          cost = cost + error_value;
        }
        i = i + 1;
      }
      if ((count > inlier_best or (count == inlier_best and cost < cost_best))) {
        inlier_best = count;
        cost_best = cost;
        pick_x = x;
        pick_y = y;
      }
      trial = trial + 1;
    }
    var sum_x: i32 = 0;
    var sum_y: i32 = 0;
    i = 0;
    while (i < 288) {
      const x: i32 = delta_x[@intCast(i)];
      const y: i32 = delta_y[@intCast(i)];
      const dx: i32 = x - pick_x;
      const dy: i32 = y - pick_y;
      if (((dx * dx) + (dy * dy)) <= 113) {
        sum_x = sum_x + x;
        sum_y = sum_y + y;
      }
      i = i + 1;
    }
    const center_x: i32 = @divTrunc(sum_x, inlier_best);
    const center_y: i32 = @divTrunc(sum_y, inlier_best);
    digest = mix(digest, (center_x + 1024));
    digest = mix(digest, (center_y + 1024));
    digest = mix(digest, inlier_best);
    digest = mix(digest, cost_best);
    frame = frame + 1;
  }
  return digest;
}
