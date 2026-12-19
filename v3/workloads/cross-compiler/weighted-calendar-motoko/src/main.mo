import Prim "mo:⛔";

func toIndex(n : Int) : Nat { assert n >= 0; Prim.abs(n) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int, value : Int) : Int {
  return (digest * 31 + value) % 16777213;
};

// Stable sort, binary-search predecessor index, DP and optimal job reconstruction.
let start = Prim.Array_init<Int>(384, 0);
let finish = Prim.Array_init<Int>(384, 0);
let reward = Prim.Array_init<Int>(384, 0);
let prev = Prim.Array_init<Int>(384, 0);
let optimum = Prim.Array_init<Int>(385, 0);
let take = Prim.Array_init<Int>(384, 0);
func benchmark() : Int {
  var digest : Int = 17;
  var calendar : Int = 0;
  while (calendar < 60) {
    var i : Int = 0;
    while (i < 384) {
      var s : Int = (i * 941 + (i / 17) * 53 + calendar * 829) % 4096;
      var e : Int = s + (i * i + calendar * 23) % 127 + 1;
      var w : Int = (i * 127 + calendar * (i % 19)) % 281 + 1;
      var j : Int = i;
      while (j > 0 and finish[toIndex(j - 1)] > e) {
        finish[toIndex(j)] := finish[toIndex(j - 1)];
        reward[toIndex(j)] := reward[toIndex(j - 1)];
        start[toIndex(j)] := start[toIndex(j - 1)];
        j := j - 1;
      };
      finish[toIndex(j)] := e;
      reward[toIndex(j)] := w;
      start[toIndex(j)] := s;
      i := i + 1;
    };
    optimum[toIndex(0)] := 0;
    i := 0;
    while (i < 384) {
      var lo : Int = 0;
      var hi : Int = i;
      while (lo < hi) {
        var mid : Int = (lo + hi) / 2;
        if (finish[toIndex(mid)] <= start[toIndex(i)]) {
          lo := mid + 1;
        } else {
          hi := mid;
        };
      };
      prev[toIndex(i)] := lo;
      var gain : Int = reward[toIndex(i)] + optimum[toIndex(lo)];
      take[toIndex(i)] := 0;
      optimum[toIndex(i + 1)] := optimum[toIndex(i)];
      if (gain > optimum[toIndex(i)]) {
        take[toIndex(i)] := 1;
        optimum[toIndex(i + 1)] := gain;
      };
      i := i + 1;
    };
    i := 384;
    digest := mix(digest, optimum[toIndex(i)]);
    while (i > 0) {
      var j : Int = i - 1;
      if (take[toIndex(j)] != 0) {
        digest := mix(digest, start[toIndex(j)]);
        digest := mix(digest, finish[toIndex(j)]);
        i := prev[toIndex(j)];
      } else {
        i := j;
      };
    };
    calendar := calendar + 1;
  };
  return digest;
};
Prim.debugPrint(debug_show Prim.abs(benchmark()));
