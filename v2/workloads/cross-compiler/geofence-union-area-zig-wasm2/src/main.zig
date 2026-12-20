var change_head: [257]i32 = @splat(0);
var event_next: [1025]i32 = @splat(0);
var event_lower: [1025]i32 = @splat(0);
var event_upper: [1025]i32 = @splat(0);
var coverage_units: [192]i32 = @splat(0);
var previous_mask: [192]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&coverage_units, 0);
    @memset(&previous_mask, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Sweeps geofence rectangles to compute union area and boundary length over a raster coordinate domain.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var zone: i32 = 0;
  while (zone < 30) {
    var x: i32 = 0;
    while (x <= 256) {
      change_head[@intCast(x)] = 0;
      x = x + 1;
    }
    resetWorkingSet();
    var y: i32 = 192;
    var item: i32 = 0;
    while (item < 512) {
      const left: i32 = @rem((((item * 73) + (@divTrunc(item, 17) * 47)) + (zone * 37)), 256);
      const lower: i32 = @rem((((item * 31) + (@divTrunc(item, 19) * 13)) + (zone * 71)), 192);
      var right: i32 = (left + 1) + @rem(((item * 19) + (zone * 17)), 27);
      var upper: i32 = (lower + 1) + @rem(((item * 83) + (zone * 41)), 19);
      if (right > 256) {
        right = 256;
      }
      if (upper > 192) {
        upper = 192;
      }
      const opening: i32 = (item * 2) + 1;
      const closing: i32 = opening + 1;
      event_next[@intCast(opening)] = change_head[@intCast(left)];
      event_lower[@intCast(opening)] = lower;
      event_upper[@intCast(opening)] = upper;
      change_head[@intCast(left)] = opening;
      event_next[@intCast(closing)] = change_head[@intCast(right)];
      event_lower[@intCast(closing)] = lower;
      event_upper[@intCast(closing)] = upper;
      change_head[@intCast(right)] = closing;
      item = item + 1;
    }
    var area: i32 = 0;
    var perimeter: i32 = 0;
    x = 0;
    while (x <= 256) {
      var event_id: i32 = change_head[@intCast(x)];
      while (event_id > 0) {
        y = event_lower[@intCast(event_id)];
        const upper: i32 = event_upper[@intCast(event_id)];
        var direction: i32 = 1;
        if (@rem(event_id, 2) == 0) {
          direction = (-1);
        }
        while (y < upper) {
          coverage_units[@intCast(y)] = coverage_units[@intCast(y)] + direction;
          y = y + 1;
        }
        event_id = event_next[@intCast(event_id)];
      }
      y = 0;
      var below: i32 = 0;
      while (y < 192) {
        var state: i32 = 0;
        if (coverage_units[@intCast(y)] > 0) {
          state = 1;
        }
        if (state != below) {
          perimeter = perimeter + 1;
        }
        if (state != previous_mask[@intCast(y)]) {
          perimeter = perimeter + 1;
        }
        previous_mask[@intCast(y)] = state;
        below = state;
        area = area + state;
        y = y + 1;
      }
      perimeter = perimeter + below;
      x = x + 1;
    }
    digest = mix(digest, area);
    digest = mix(digest, perimeter);
    zone = zone + 1;
  }
  return digest;
}
