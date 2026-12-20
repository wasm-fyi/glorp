var amplitude: [88]i32 = @splat(0);
var target_amp: [88]i32 = @splat(0);
var release_tick: [88]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&amplitude, 0);
    @memset(&release_tick, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Tracks string envelope decay and sympathetically coupled dampers through repeated pedal changes.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var performance: i32 = 0;
  while (performance < 45) {
    resetWorkingSet();
    var note: i32 = 0;
    var tick: i32 = 0;
    while (tick < 240) {
      const attack: i32 = @rem(((17 * tick) + (11 * performance)), 88);
      amplitude[@intCast(attack)] = 370 + @rem(((19 * tick) + (17 * performance)), 600);
      release_tick[@intCast(attack)] = (tick + 3) + @rem(tick, 17);
      const pedal: i32 = @rem((@divTrunc(tick, 7) + performance), 5);
      note = 0;
      while (note < 88) {
        var level: i32 = amplitude[@intCast(note)];
        if (tick >= release_tick[@intCast(note)]) {
          level = @divTrunc((level * (7 + pedal)), 13);
        } else {
          level = @divTrunc((level * 17), 19);
        }
        if ((note >= 12 and pedal >= 3)) {
          level = level + @divTrunc(amplitude[@intCast((note - 12))], 19);
        }
        target_amp[@intCast(note)] = level;
        note = note + 1;
      }
      note = 0;
      var envelope: i32 = 0;
      while (note < 88) {
        amplitude[@intCast(note)] = target_amp[@intCast(note)];
        envelope = envelope + (amplitude[@intCast(note)] * (1 + @rem(note, 7)));
        note = note + 1;
      }
      if (@rem(tick, 6) == 5) {
        digest = mix(digest, envelope);
      }
      tick = tick + 1;
    }
    performance = performance + 1;
  }
  return digest;
}
