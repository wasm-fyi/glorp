var head_at: [513]i32 = @splat(0);
var next_event: [1537]i32 = @splat(0);
var height_of: [1537]i32 = @splat(0);
var population: [257]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Extracts an industrial floor obstruction skyline using linked interval events and a bounded height multiset.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var facility: i32 = 0;
  while (facility < 30) {
    var x: i32 = 0;
    while (x <= 512) {
      head_at[@intCast(x)] = 0;
      x = x + 1;
    }
    var elevation: i32 = 0;
    while (elevation <= 256) {
      population[@intCast(elevation)] = 0;
      elevation = elevation + 1;
    }
    var item: i32 = 0;
    while (item < 768) {
      const left: i32 = @rem((((item * 131) + (@divTrunc(item, 29) * 17)) + (facility * 67)), 512);
      var right: i32 = (left + 2) + @rem(((item * 17) + (facility * 23)), 57);
      if (right > 512) {
        right = 512;
      }
      elevation = 1 + @rem((((item * 31) + (@divTrunc(item, 17) * 7)) + (facility * 43)), 256);
      const open_edge: i32 = (item * 2) + 1;
      const close_edge: i32 = open_edge + 1;
      next_event[@intCast(open_edge)] = head_at[@intCast(left)];
      height_of[@intCast(open_edge)] = elevation;
      head_at[@intCast(left)] = open_edge;
      next_event[@intCast(close_edge)] = head_at[@intCast(right)];
      height_of[@intCast(close_edge)] = elevation;
      head_at[@intCast(right)] = close_edge;
      item = item + 1;
    }
    x = 0;
    var peak: i32 = 0;
    var previous: i32 = 0;
    var filled_area: i32 = 0;
    while (x <= 512) {
      var event_id: i32 = head_at[@intCast(x)];
      while (event_id > 0) {
        elevation = height_of[@intCast(event_id)];
        if (@rem(event_id, 2) == 1) {
          population[@intCast(elevation)] = population[@intCast(elevation)] + 1;
          if (elevation > peak) {
            peak = elevation;
          }
        } else {
          population[@intCast(elevation)] = population[@intCast(elevation)] - 1;
        }
        event_id = next_event[@intCast(event_id)];
      }
      while ((peak > 0 and population[@intCast(peak)] == 0)) {
        peak = peak - 1;
      }
      if (peak != previous) {
        digest = mix(digest, x);
        digest = mix(digest, peak);
        previous = peak;
      }
      filled_area = filled_area + peak;
      x = x + 1;
    }
    digest = mix(digest, filled_area);
    facility = facility + 1;
  }
  return digest;
}
