var sample_block: [256]i32 = @splat(0);
var power: [256]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&power, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Decodes multiplexed instrument channels and ranks dominant Walsh coefficients over synchronized sample blocks.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var instrument: i32 = 0;
  while (instrument < 32) {
    resetWorkingSet();
    var bin: i32 = 256;
    var frame: i32 = 0;
    while (frame < 24) {
      var sample: i32 = 0;
      while (sample < 256) {
        var carriers: i32 = 0;
        var lane: i32 = 1;
        while (lane <= 8) {
          var speaker: i32 = @rem((((instrument * 37) + (frame * 11)) + (lane * 53)), 256);
          var code_sign: i32 = 1;
          var address: i32 = sample;
          while ((address > 0 and speaker > 0)) {
            if ((@rem(address, 2) == 1 and @rem(speaker, 2) == 1)) {
              code_sign = 0 - code_sign;
            }
            address = @divTrunc(address, 2);
            speaker = @divTrunc(speaker, 2);
          }
          carriers = carriers + (code_sign * ((13 + (lane * lane)) + @rem(frame, 7)));
          lane = lane + 1;
        }
        sample_block[@intCast(sample)] = (carriers + @rem((((sample * 31) + (instrument * 13)) + (frame * 17)), 61)) - 30;
        sample = sample + 1;
      }
      var stride: i32 = 1;
      while (stride < 256) {
        var group: i32 = 0;
        while (group < 256) {
          var item: i32 = 0;
          while (item < stride) {
            const left: i32 = group + item;
            const right: i32 = left + stride;
            const a: i32 = sample_block[@intCast(left)];
            const b: i32 = sample_block[@intCast(right)];
            sample_block[@intCast(left)] = a + b;
            sample_block[@intCast(right)] = a - b;
            item = item + 1;
          }
          group = group + (stride * 2);
        }
        stride = stride * 2;
      }
      bin = 0;
      while (bin < 256) {
        var coefficient: i32 = sample_block[@intCast(bin)];
        if (coefficient < 0) {
          coefficient = 0 - coefficient;
        }
        power[@intCast(bin)] = power[@intCast(bin)] + coefficient;
        bin = bin + 1;
      }
      frame = frame + 1;
    }
    var place: i32 = 0;
    while (place < 12) {
      var best: i32 = 0;
      bin = 1;
      while (bin < 256) {
        if (power[@intCast(bin)] > power[@intCast(best)]) {
          best = bin;
        }
        bin = bin + 1;
      }
      digest = mix(digest, best);
      digest = mix(digest, power[@intCast(best)]);
      power[@intCast(best)] = 0;
      place = place + 1;
    }
    instrument = instrument + 1;
  }
  return digest;
}
