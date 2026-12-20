var word_width: [384]i32 = @splat(0);
var break_fee: [384]i32 = @splat(0);
var plan_cost: [385]i32 = @splat(0);
var line_stop: [384]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Lays out variable-width paragraphs using cubic raggedness, break penalties and line reconstruction.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var document: i32 = 0;
  while (document < 40) {
    const words: i32 = 300 + @rem((document * 47), 85);
    const margin: i32 = 92 + @rem(document, 41);
    var pos: i32 = 0;
    while (pos < words) {
      word_width[@intCast(pos)] = 2 + @rem((((pos * 13) + (document * 7)) + (@divTrunc(pos, 11) * 19)), 19);
      break_fee[@intCast(pos)] = @rem(((pos * 19) + (document * 17)), 79);
      pos = pos + 1;
    }
    plan_cost[@intCast(words)] = 0;
    pos = words;
    while (pos > 0) {
      pos = pos - 1;
      var width: i32 = 0;
      var best: i32 = 100000000;
      var best_end: i32 = pos + 1;
      var next_pos: i32 = pos;
      while ((next_pos < words and width <= margin)) {
        width = width + word_width[@intCast(next_pos)];
        if (width <= margin) {
          const remaining: i32 = margin - width;
          var fee: i32 = plan_cost[@intCast((next_pos + 1))];
          if ((next_pos + 1) < words) {
            fee = (fee + ((remaining * remaining) * remaining)) + break_fee[@intCast(next_pos)];
          }
          if (fee < best) {
            best = fee;
            best_end = next_pos + 1;
          }
        }
        width = width + 2;
        next_pos = next_pos + 1;
      }
      plan_cost[@intCast(pos)] = best;
      line_stop[@intCast(pos)] = best_end;
    }
    digest = mix(digest, plan_cost[@intCast(0)]);
    pos = 0;
    while (pos < words) {
      const next_pos: i32 = line_stop[@intCast(pos)];
      digest = mix(digest, (next_pos - pos));
      pos = next_pos;
    }
    document = document + 1;
  }
  return digest;
}
