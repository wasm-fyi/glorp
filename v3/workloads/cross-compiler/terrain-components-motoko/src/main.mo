import Prim "mo:⛔";

func toIndex(n : Int) : Nat { assert n >= 0; Prim.abs(n) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int, value : Int) : Int {
  return (digest * 31 + value) % 16777213;
};

// Union-find labeling of islands in tiled categorical terrain with per-region bounds.
let parents = Prim.Array_init<Int>(9600, 0);
let size = Prim.Array_init<Int>(9600, 0);
let mins = Prim.Array_init<Int>(9600, 0);
let maxs = Prim.Array_init<Int>(9600, 0);
func root(x : Int) : Int {
  var node : Int = x;
  while (parents[toIndex(node)] != node) {
    parents[toIndex(node)] := parents[toIndex(parents[toIndex(node)])];
    node := parents[toIndex(node)];
  };
  return node;
};
func merge(first : Int, second : Int) : Int {
  var a : Int = root(first);
  var b : Int = root(second);
  if (a != b) {
    if (size[toIndex(b)] > size[toIndex(a)] or (size[toIndex(b)] == size[toIndex(a)] and b < a)) {
      var temp : Int = a;
      a := b;
      b := temp;
    };
    parents[toIndex(b)] := a;
    size[toIndex(a)] := size[toIndex(a)] + size[toIndex(b)];
    if (mins[toIndex(b)] < mins[toIndex(a)]) {
      mins[toIndex(a)] := mins[toIndex(b)];
    };
    if (maxs[toIndex(b)] > maxs[toIndex(a)]) {
      maxs[toIndex(a)] := maxs[toIndex(b)];
    };
  };
  return 0;
};
func elevation(p : Int, season : Int) : Int {
  var x : Int = p % 120;
  var y : Int = p / 120;
  return (((x / 9) * (y / 7) * 5 + (x * 79 + y * 43 + season * 37) % 53) % 37) / 17;
};
func benchmark() : Int {
  var digest : Int = 17;
  var season : Int = 0;
  while (season < 30) {
    var p : Int = 0;
    while (p < 9600) {
      parents[toIndex(p)] := p;
      size[toIndex(p)] := 1;
      mins[toIndex(p)] := p;
      maxs[toIndex(p)] := p;
      p := p + 1;
    };
    p := 0;
    while (p < 9600) {
      var h : Int = elevation(p, season);
      if (h != 0) {
        if (p % 120 != 0 and elevation(p - 1, season) == h) {
          ignore merge(p, p - 1);
        };
        if (p >= 120 and elevation(p - 120, season) == h) {
          ignore merge(p, p - 120);
        };
      };
      p := p + 1;
    };
    p := 0;
    while (p < 9600) {
      if (elevation(p, season) != 0) {
        var r : Int = root(p);
        if (p == mins[toIndex(r)]) {
          digest := mix(digest, p);
          digest := mix(digest, size[toIndex(r)]);
          digest := mix(digest, maxs[toIndex(r)]);
        };
      };
      p := p + 1;
    };
    season := season + 1;
  };
  return digest;
};
Prim.debugPrint(debug_show Prim.abs(benchmark()));
