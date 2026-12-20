var accepted: [64]i32 = @splat(0);
var waits: [64]i32 = @splat(0);
var active_staff: [64]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&accepted, 0);
    @memset(&waits, 0);
    @memset(&active_staff, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Smooths per-depot dispatch demand under volume windows, short retry queues and hysteretic staffing limits.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var cycle: i32 = 0;
  while (cycle < 33) {
    resetWorkingSet();
    var depot: i32 = 0;
    var minute: i32 = 0;
    while (minute < 360) {
      depot = 0;
      while (depot < 64) {
        const inbound: i32 = @rem((((31 * depot) + (29 * minute)) + (@divTrunc(minute, 17) * cycle)), 91);
        const waiting: i32 = waits[@intCast(depot)] + inbound;
        if ((waiting > 81 and active_staff[@intCast(depot)] < 6)) {
          active_staff[@intCast(depot)] = active_staff[@intCast(depot)] + 1;
        } else if ((waiting < 29 and active_staff[@intCast(depot)] > 0)) {
          active_staff[@intCast(depot)] = active_staff[@intCast(depot)] - 1;
        }
        var shipped: i32 = (14 + (active_staff[@intCast(depot)] * 6)) + @rem(depot, 11);
        if (shipped > waiting) {
          shipped = waiting;
        }
        waits[@intCast(depot)] = waiting - shipped;
        if (waits[@intCast(depot)] > 137) {
          waits[@intCast(depot)] = 137;
        }
        accepted[@intCast(depot)] = accepted[@intCast(depot)] + shipped;
        depot = depot + 1;
      }
      minute = minute + 1;
    }
    depot = 0;
    while (depot < 64) {
      digest = mix(digest, ((accepted[@intCast(depot)] + (91 * waits[@intCast(depot)])) + active_staff[@intCast(depot)]));
      depot = depot + 1;
    }
    cycle = cycle + 1;
  }
  return digest;
}
