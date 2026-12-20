var pool: [48]i32 = @splat(0);
var previous_release: [48]i32 = @splat(0);
var capacity: [48]i32 = @splat(0);
var irrigation_shortfall: [48]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&irrigation_shortfall, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Simulates daily river-cascade dispatch under turbine ramp limits, spill events, and minimum downstream flow.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var basin: i32 = 0;
  while (basin < 24) {
    resetWorkingSet();
    var station: i32 = 0;
    while (station < 48) {
      capacity[@intCast(station)] = 11000 + @rem(((station * 1717) + (basin * 1277)), 27001);
      pool[@intCast(station)] = @divTrunc((capacity[@intCast(station)] * 2), 3);
      previous_release[@intCast(station)] = 0;
      station = station + 1;
    }
    var day: i32 = 0;
    while (day < 365) {
      var upstream: i32 = 0;
      const storm_cycle: i32 = @rem((((day * 13) + @divTrunc(day, 17)) + (basin * 31)), 97);
      var energy: i32 = 0;
      var overflow: i32 = 0;
      station = 0;
      while (station < 48) {
        var inflow: i32 = @rem((((day * 151) + (station * 83)) + (basin * 47)), 989);
        if ((storm_cycle > 78 and @rem(((station * 19) + (day * 7)), 39) < 23)) {
          inflow = (inflow + 1017) + (storm_cycle * 43);
        }
        const demand: i32 = 850 + @rem((((station * 59) + (basin * 173)) + (day * 23)), 2400);
        const stored: i32 = (pool[@intCast(station)] + upstream) + inflow;
        const reserve: i32 = @divTrunc(capacity[@intCast(station)], 7);
        const target: i32 = @divTrunc((stored - reserve), 6) + (@rem(station, 11) * 73);
        var release: i32 = target;
        const ramp: i32 = 230 + @rem(((station * 17) + (basin * 7)), 200);
        if (release > (previous_release[@intCast(station)] + ramp)) {
          release = previous_release[@intCast(station)] + ramp;
        }
        if (release < (previous_release[@intCast(station)] - ramp)) {
          release = previous_release[@intCast(station)] - ramp;
        }
        if (release < 0) {
          release = 0;
        }
        if (release > stored) {
          release = stored;
        }
        if (release > 3460) {
          release = 3460;
        }
        var remaining: i32 = stored - release;
        var spill: i32 = 0;
        if (remaining > capacity[@intCast(station)]) {
          spill = remaining - capacity[@intCast(station)];
          remaining = capacity[@intCast(station)];
        }
        const supply: i32 = release + spill;
        if (supply < demand) {
          irrigation_shortfall[@intCast(station)] = (irrigation_shortfall[@intCast(station)] + demand) - supply;
        }
        var allocation: i32 = demand;
        if (allocation > @divTrunc(supply, 3)) {
          allocation = @divTrunc(supply, 3);
        }
        upstream = supply - allocation;
        energy = energy + (release * (12 + @divTrunc(remaining, 1024)));
        overflow = overflow + spill;
        pool[@intCast(station)] = remaining;
        previous_release[@intCast(station)] = release;
        station = station + 1;
      }
      digest = mix(digest, energy);
      digest = mix(digest, overflow);
      day = day + 1;
    }
    station = 0;
    while (station < 48) {
      digest = mix(digest, pool[@intCast(station)]);
      digest = mix(digest, irrigation_shortfall[@intCast(station)]);
      station = station + 1;
    }
    basin = basin + 1;
  }
  return digest;
}
