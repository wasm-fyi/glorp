var left: [320]i32 = @splat(0);
var right: [301]i32 = @splat(0);
var score: [97263]i32 = @splat(0);
var step: [97263]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Weighted edit distance and edit-script reconstruction for document revisions.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var revision: i32 = 0;
  while (revision < 12) {
    var i: i32 = 0;
    while (i < 320) {
      left[@intCast(i)] = @rem((((@divTrunc(i, 7) * 8191) + (i * 131)) + (revision * @rem(i, 43))), 79);
      i = i + 1;
    }
    var j: i32 = 0;
    while (j < 301) {
      right[@intCast(j)] = left[@intCast((j + (@divTrunc(j, 63) * 3)))];
      if (@rem((j + revision), 11) == 0) {
        right[@intCast(j)] = @rem((right[@intCast(j)] + j), 79);
      }
      j = j + 1;
    }
    i = 0;
    while (i <= 320) {
      score[@intCast((i * 302))] = i * 3;
      step[@intCast((i * 302))] = 1;
      i = i + 1;
    }
    j = 0;
    while (j <= 301) {
      score[@intCast(j)] = j * 4;
      step[@intCast(j)] = 2;
      j = j + 1;
    }
    i = 1;
    while (i <= 320) {
      j = 1;
      while (j <= 301) {
        const cell: i32 = (i * 302) + j;
        var subCost: i32 = 6;
        if (left[@intCast((i - 1))] == right[@intCast((j - 1))]) {
          subCost = 0;
        }
        var best: i32 = score[@intCast((cell - 303))] + subCost;
        var move: i32 = 0;
        if ((score[@intCast((cell - 302))] + 3) < best) {
          best = score[@intCast((cell - 302))] + 3;
          move = 1;
        }
        if ((score[@intCast((cell - 1))] + 4) < best) {
          best = score[@intCast((cell - 1))] + 4;
          move = 2;
        }
        score[@intCast(cell)] = best;
        step[@intCast(cell)] = move;
        j = j + 1;
      }
      i = i + 1;
    }
    i = 320;
    j = 301;
    digest = mix(digest, score[@intCast(((i * 302) + j))]);
    while ((i != 0 or j != 0)) {
      const move: i32 = step[@intCast(((i * 302) + j))];
      digest = mix(digest, move);
      if (move != 2) {
        i = i - 1;
      }
      if (move != 1) {
        j = j - 1;
      }
    }
    revision = revision + 1;
  }
  return digest;
}
