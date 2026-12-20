import Prim "mo:⛔";

func toIndex(n : Int) : Nat { assert n >= 0; Prim.abs(n) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int, value : Int) : Int {
  return (digest * 31 + value) % 16777213;
};

// Dijkstra routing over a directed cost grid with intermittent blocked roads.
let dist = Prim.Array_init<Int>(768, 0);
let todo = Prim.Array_init<Int>(768, 0);
func relax(here : Int, there : Int, weight : Int) : Int {
  if (todo[toIndex(there)] == 0 and dist[toIndex(here)] + weight < dist[toIndex(there)]) {
    dist[toIndex(there)] := dist[toIndex(here)] + weight;
  };
  return 0;
};
func benchmark() : Int {
  var digest : Int = 17;
  var source : Int = 0;
  while (source < 8) {
    var i : Int = 0;
    while (i < 768) {
      dist[toIndex(i)] := 100000;
      todo[toIndex(i)] := 0;
      i := i + 1;
    };
    dist[toIndex(source * 91)] := 0;
    var work : Int = 0;
    label search while (work < 768) {
      var here : Int = -1;
      var best : Int = 100000;
      i := 0;
      while (i < 768) {
        if (todo[toIndex(i)] == 0 and dist[toIndex(i)] < best) {
          here := i;
          best := dist[toIndex(i)];
        };
        i := i + 1;
      };
      if (here < 0) {
        break search;
      };
      todo[toIndex(here)] := 1;
      var cost : Int = (here * 97 + source * 11) % 31;
      if (here % 32 != 0 and cost != 5) {
        ignore relax(here, here - 1, cost + 1);
      };
      if (here % 32 != 31 and cost != 7) {
        ignore relax(here, here + 1, cost + 3);
      };
      if (here >= 32 and cost != 11) {
        ignore relax(here, here - 32, (cost * 3) % 19 + 2);
      };
      if (here < 736 and cost != 13) {
        ignore relax(here, here + 32, (cost * 7) % 23 + 1);
      };
      work := work + 1;
    };
    i := 0;
    while (i < 768) {
      digest := mix(digest, dist[toIndex(i)]);
      i := i + 1;
    };
    source := source + 1;
  };
  return digest;
};
Prim.debugPrint(debug_show Prim.abs(benchmark()));
