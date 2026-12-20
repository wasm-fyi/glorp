var coordinates_y: [512]i32 = @splat(0);
var selected: [512]i32 = @splat(0);
var stack_left: [512]i32 = @splat(0);
var stack_right: [512]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Simplifies dense survey tracks by recursive splitting with an L1-scaled point-to-line error bound.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var survey: i32 = 0;
  while (survey < 42) {
    var point: i32 = 0;
    while (point < 512) {
      var phase: i32 = @rem((point * (3 + @rem(survey, 5))), 190);
      if (phase >= 95) {
        phase = 190 - phase;
      }
      coordinates_y[@intCast(point)] = (phase * (2 + @rem(@divTrunc(point, 113), 3))) + @rem(((point * 19) + (survey * 23)), 27);
      selected[@intCast(point)] = 0;
      point = point + 1;
    }
    selected[@intCast(0)] = 1;
    selected[@intCast(511)] = 1;
    stack_left[@intCast(0)] = 0;
    stack_right[@intCast(0)] = 511;
    var depth: i32 = 1;
    const tolerance: i32 = 4 + @rem(survey, 14);
    while (depth > 0) {
      depth = depth - 1;
      const left: i32 = stack_left[@intCast(depth)];
      const right: i32 = stack_right[@intCast(depth)];
      const dy: i32 = coordinates_y[@intCast(right)] - coordinates_y[@intCast(left)];
      const dx: i32 = right - left;
      var scale: i32 = dx + dy;
      if (dy < 0) {
        scale = dx - dy;
      }
      var furthest: i32 = 0;
      var error_value: i32 = scale * tolerance;
      point = left + 1;
      while (point < right) {
        const vertical: i32 = coordinates_y[@intCast(point)] - coordinates_y[@intCast(left)];
        var cross: i32 = (vertical * dx) - ((point - left) * dy);
        if (cross < 0) {
          cross = 0 - cross;
        }
        if (cross > error_value) {
          error_value = cross;
          furthest = point;
        }
        point = point + 1;
      }
      if (furthest > 0) {
        selected[@intCast(furthest)] = 1;
        stack_left[@intCast(depth)] = left;
        stack_right[@intCast(depth)] = furthest;
        stack_left[@intCast((depth + 1))] = furthest;
        stack_right[@intCast((depth + 1))] = right;
        depth = depth + 2;
      }
    }
    point = 0;
    while (point < 512) {
      if (selected[@intCast(point)] == 1) {
        digest = mix(digest, point);
        digest = mix(digest, coordinates_y[@intCast(point)]);
      }
      point = point + 1;
    }
    survey = survey + 1;
  }
  return digest;
}
