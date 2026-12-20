var zone_light: [96]i32 = @splat(0);
var lighting_minutes: [96]i32 = @splat(0);
var curtain: [96]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&lighting_minutes, 0);
    @memset(&curtain, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Integrates moving exterior shadows across a greenhouse bay and resolves competing curtain levels.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var day: i32 = 0;
  while (day < 30) {
    resetWorkingSet();
    var room: i32 = 0;
    var hour: i32 = 0;
    while (hour < 112) {
      room = 0;
      while (room < 96) {
        const shade: i32 = @rem((((room * 37) + (7 * @divTrunc(hour, 5))) + (day * 19)), 77);
        var solar: i32 = 48 + @rem(((hour * 31) + (day * 11)), 137);
        if (shade < 28) {
          solar = @divTrunc((solar * (23 + shade)), 63);
        }
        const desired: i32 = @rem((room + (3 * day)), 37) + 101;
        if ((solar > (desired + 19) and curtain[@intCast(room)] < 4)) {
          curtain[@intCast(room)] = curtain[@intCast(room)] + 1;
        } else if ((solar < (desired - 12) and curtain[@intCast(room)] > 0)) {
          curtain[@intCast(room)] = curtain[@intCast(room)] - 1;
        }
        zone_light[@intCast(room)] = @divTrunc((solar * (8 - curtain[@intCast(room)])), 8);
        room = room + 1;
      }
      room = 0;
      while (room < 96) {
        const diffuse: i32 = @divTrunc((((zone_light[@intCast(room)] * 6) + zone_light[@intCast(@rem((room + 95), 96))]) + zone_light[@intCast(@rem((room + 1), 96))]), 8);
        if (diffuse >= 96) {
          lighting_minutes[@intCast(room)] = lighting_minutes[@intCast(room)] + 5;
        }
        room = room + 1;
      }
      hour = hour + 1;
    }
    room = 0;
    while (room < 96) {
      digest = mix(digest, ((lighting_minutes[@intCast(room)] * 3) + curtain[@intCast(room)]));
      room = room + 1;
    }
    day = day + 1;
  }
  return digest;
}
