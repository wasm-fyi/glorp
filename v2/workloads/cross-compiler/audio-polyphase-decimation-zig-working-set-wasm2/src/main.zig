var signal_block: [4128]i32 = @splat(0);
var filter_tap: [32]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Decimates multi-channel recording segments with an integer polyphase FIR and a soft output limiter.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var track: i32 = 0;
  while (track < 30) {
    @memset(@as([*]u8, @ptrCast(&signal_block))[0..@as(usize, @intCast(32 * 4))], 0);
    var slot: i32 = 0;
    while (slot < 32) {
      var distance: i32 = slot;
      if (slot >= 16) {
        distance = 31 - slot;
      }
      var coefficient: i32 = distance * (distance + 1);
      if ((@rem(distance, 6) < 3 and distance < 12)) {
        coefficient = 0 - coefficient;
      }
      filter_tap[@intCast(slot)] = coefficient;
      slot = slot + 1;
    }
    var i: i32 = 0;
    while (i < 4096) {
      var phase: i32 = @rem((i * (31 + @rem(track, 11))), 1024);
      if (phase >= 512) {
        phase = 1023 - phase;
      }
      var overtone: i32 = @rem(((i * (47 + @rem(track, 13))) + (@divTrunc(i, 79) * 17)), 576);
      if (overtone >= 288) {
        overtone = 575 - overtone;
      }
      signal_block[@intCast((i + 32))] = (((phase - 256) * 31) + ((overtone - 144) * 13)) + @rem(((i * 157) + (track * 13)), 89);
      i = i + 1;
    }
    var current: i32 = 0;
    while (current < 4096) {
      var phase: i32 = 0;
      var filtered: i32 = 0;
      while (phase < 4) {
        slot = phase;
        var partial: i32 = 0;
        while (slot < 32) {
          partial = partial + (filter_tap[@intCast(slot)] * signal_block[@intCast(((current + 32) - slot))]);
          slot = slot + 4;
        }
        filtered = filtered + partial;
        phase = phase + 1;
      }
      var sample: i32 = @divTrunc(filtered, 256);
      if (sample > 16000) {
        const excess: i32 = sample - 16000;
        sample = 16000 + @divTrunc(excess, 4);
      } else if (sample < (-16000)) {
        const excess: i32 = sample + 16000;
        sample = (-16000) + @divTrunc(excess, 4);
      }
      digest = mix(digest, (sample + 65536));
      current = current + 4;
    }
    track = track + 1;
  }
  return digest;
}
