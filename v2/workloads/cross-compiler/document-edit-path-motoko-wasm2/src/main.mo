import Prim "mo:⛔";

func toIndex(n : Int) : Nat { assert n >= 0; Prim.abs(n) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int, value : Int) : Int {
  return (digest * 31 + value) % 16777213;
};

// Weighted edit distance and edit-script reconstruction for document revisions.
let left = Prim.Array_init<Int>(320, 0);
let right = Prim.Array_init<Int>(301, 0);
let score = Prim.Array_init<Int>(97263, 0);
let step = Prim.Array_init<Int>(97263, 0);
func benchmark() : Int {
  var digest : Int = 17;
  var revision : Int = 0;
  while (revision < 12) {
    var i : Int = 0;
    while (i < 320) {
      left[toIndex(i)] := ((i / 7) * 8191 + i * 131 + revision * (i % 43)) % 79;
      i := i + 1;
    };
    var j : Int = 0;
    while (j < 301) {
      right[toIndex(j)] := left[toIndex(j + (j / 63) * 3)];
      if ((j + revision) % 11 == 0) {
        right[toIndex(j)] := (right[toIndex(j)] + j) % 79;
      };
      j := j + 1;
    };
    i := 0;
    while (i <= 320) {
      score[toIndex(i * 302)] := i * 3;
      step[toIndex(i * 302)] := 1;
      i := i + 1;
    };
    j := 0;
    while (j <= 301) {
      score[toIndex(j)] := j * 4;
      step[toIndex(j)] := 2;
      j := j + 1;
    };
    i := 1;
    while (i <= 320) {
      j := 1;
      while (j <= 301) {
        var cell : Int = i * 302 + j;
        var subCost : Int = 6;
        if (left[toIndex(i - 1)] == right[toIndex(j - 1)]) {
          subCost := 0;
        };
        var best : Int = score[toIndex(cell - 303)] + subCost;
        var move : Int = 0;
        if (score[toIndex(cell - 302)] + 3 < best) {
          best := score[toIndex(cell - 302)] + 3;
          move := 1;
        };
        if (score[toIndex(cell - 1)] + 4 < best) {
          best := score[toIndex(cell - 1)] + 4;
          move := 2;
        };
        score[toIndex(cell)] := best;
        step[toIndex(cell)] := move;
        j := j + 1;
      };
      i := i + 1;
    };
    i := 320;
    j := 301;
    digest := mix(digest, score[toIndex(i * 302 + j)]);
    while (i != 0 or j != 0) {
      var move : Int = step[toIndex(i * 302 + j)];
      digest := mix(digest, move);
      if (move != 2) {
        i := i - 1;
      };
      if (move != 1) {
        j := j - 1;
      };
    };
    revision := revision + 1;
  };
  return digest;
};
Prim.debugPrint(debug_show Prim.abs(benchmark()));
