var cooling: [32]i32 = @splat(0);
var evaporator: [32]i32 = @splat(0);
var defrost: [32]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&cooling, 0);
    @memset(&defrost, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Models refrigeration hysteresis and staggered defrost schedules for a series of rink compressor circuits.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var week: i32 = 0;
  while (week < 46) {
    resetWorkingSet();
    var circuit: i32 = 0;
    circuit = 0;
    while (circuit < 32) {
      evaporator[@intCast(circuit)] = 190 + @rem(((17 * circuit) + (week * 11)), 79);
      circuit = circuit + 1;
    }
    var clock: i32 = 0;
    while (clock < 1320) {
      var draw: i32 = 0;
      circuit = 0;
      while (circuit < 32) {
        const ambient: i32 = 1 + @rem((((9 * @divTrunc(clock, 11)) + (week * 7)) + circuit), 7);
        if (@rem((clock + (23 * circuit)), 137) == 0) {
          defrost[@intCast(circuit)] = 4 + @rem(circuit, 7);
        }
        if (defrost[@intCast(circuit)] > 0) {
          cooling[@intCast(circuit)] = 0;
          defrost[@intCast(circuit)] = defrost[@intCast(circuit)] - 1;
        } else if (evaporator[@intCast(circuit)] > (211 + @rem(circuit, 11))) {
          cooling[@intCast(circuit)] = 1;
        } else if (evaporator[@intCast(circuit)] < (174 + @rem(circuit, 7))) {
          cooling[@intCast(circuit)] = 0;
        }
        evaporator[@intCast(circuit)] = (evaporator[@intCast(circuit)] + ambient) - (cooling[@intCast(circuit)] * (5 + @rem(circuit, 6)));
        draw = (draw + (cooling[@intCast(circuit)] * (83 + circuit))) + (defrost[@intCast(circuit)] * 9);
        circuit = circuit + 1;
      }
      if (@rem(clock, 13) == 12) {
        digest = mix(digest, draw);
      }
      clock = clock + 1;
    }
    week = week + 1;
  }
  return digest;
}
