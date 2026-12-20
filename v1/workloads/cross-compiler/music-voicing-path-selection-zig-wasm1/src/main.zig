var candidate_low: [96]i32 = @splat(0);
var candidate_high: [96]i32 = @splat(0);
var previous_score: [96]i32 = @splat(0);
var next_score: [96]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Chooses playable four-part chord voicings with phrase anchors, hand-span limits, and smooth movement.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var piece: i32 = 0;
  while (piece < 28) {
    var item: i32 = 0;
    while (item < 96) {
      candidate_low[@intCast(item)] = 0;
      candidate_high[@intCast(item)] = 0;
      previous_score[@intCast(item)] = 0;
      item = item + 1;
    }
    var beat: i32 = 0;
    while (beat < 384) {
      const root: i32 = @rem((((beat * 17) + (@divTrunc(beat, 5) * 3)) + (piece * 11)), 12);
      const quality: i32 = @rem((@divTrunc(beat, 7) + (piece * 11)), 4);
      const phrase: i32 = @rem(beat, 16);
      item = 0;
      while (item < 96) {
        const low: i32 = (39 + root) + @rem(((item * 7) + (piece * 11)), 25);
        const high: i32 = (low + 7) + @rem(((quality * 71) + (item * 17)), 22);
        var score: i32 = 1000000;
        if (((high - low) <= 22 and high < 92)) {
          var local_cost: i32 = @rem(((@divTrunc(high, 3) + @divTrunc(low, 5)) + (quality * 17)), 23);
          if ((phrase == 15 and @rem(item, 4) != 0)) {
            local_cost = local_cost + 47;
          }
          if (beat == 0) {
            score = local_cost;
          } else {
            var previous: i32 = 0;
            while (previous < 96) {
              var lower_jump: i32 = low - candidate_low[@intCast(previous)];
              var upper_jump: i32 = high - candidate_high[@intCast(previous)];
              if (lower_jump < 0) {
                lower_jump = 0 - lower_jump;
              }
              if (upper_jump < 0) {
                upper_jump = 0 - upper_jump;
              }
              const step: i32 = ((previous_score[@intCast(previous)] + (3 * lower_jump)) + (5 * upper_jump)) + local_cost;
              if (((lower_jump + upper_jump) < 21 and step < score)) {
                score = step;
              }
              previous = previous + 1;
            }
          }
        }
        next_score[@intCast(item)] = score;
        item = item + 1;
      }
      var best: i32 = 1000000;
      item = 0;
      while (item < 96) {
        candidate_low[@intCast(item)] = (39 + root) + @rem(((item * 7) + (piece * 11)), 25);
        candidate_high[@intCast(item)] = (candidate_low[@intCast(item)] + 7) + @rem(((quality * 71) + (item * 17)), 22);
        previous_score[@intCast(item)] = next_score[@intCast(item)];
        if (next_score[@intCast(item)] < best) {
          best = next_score[@intCast(item)];
        }
        item = item + 1;
      }
      digest = mix(digest, best);
      beat = beat + 1;
    }
    piece = piece + 1;
  }
  return digest;
}
