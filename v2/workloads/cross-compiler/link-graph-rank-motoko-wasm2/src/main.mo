import Prim "mo:⛔";

func toIndex(n : Int) : Nat { assert n >= 0; Prim.abs(n) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int, value : Int) : Int {
  return (digest * 31 + value) % 16777213;
};

// Builds compressed adjacency for eight site crawls and computes fixed-point link rank.
let offsets = Prim.Array_init<Int>(769, 0);
let links = Prim.Array_init<Int>(6912, 0);
let rank_scores = Prim.Array_init<Int>(768, 0);
let next_scores = Prim.Array_init<Int>(768, 0);
func benchmark() : Int {
  var digest : Int = 17;
  var crawl : Int = 0;
  while (crawl < 8) {
    var page : Int = 0;
    var used : Int = 0;
    while (page < 768) {
      offsets[toIndex(page)] := used;
      var degree : Int = (page * 7 + page / 11 + crawl * 3) % 10;
      var j : Int = 0;
      while (j < degree) {
        var neighbor : Int = (page * 13 + j * j * 31 + j * (crawl + 47) + crawl * 11) % 768;
        if (j < 3) {
          neighbor := (page / 24) * 24 + (page * 7 + j * 5 + crawl) % 24;
        };
        links[toIndex(used)] := neighbor;
        used := used + 1;
        j := j + 1;
      };
      rank_scores[toIndex(page)] := 10000;
      page := page + 1;
    };
    offsets[toIndex(768)] := used;
    var round : Int = 0;
    while (round < 36) {
      var dangling : Int = 0;
      page := 0;
      while (page < 768) {
        next_scores[toIndex(page)] := 0;
        page := page + 1;
      };
      page := 0;
      while (page < 768) {
        var j : Int = offsets[toIndex(page)];
        var edge_end : Int = offsets[toIndex(page + 1)];
        if (j == edge_end) {
          dangling := dangling + rank_scores[toIndex(page)];
        } else {
          var share : Int = rank_scores[toIndex(page)] / (edge_end - j);
          while (j < edge_end) {
            var neighbor : Int = links[toIndex(j)];
            next_scores[toIndex(neighbor)] := next_scores[toIndex(neighbor)] + share;
            j := j + 1;
          };
        };
        page := page + 1;
      };
      page := 0;
      while (page < 768) {
        rank_scores[toIndex(page)] := 1300 + (next_scores[toIndex(page)] + dangling / 768) * 87 / 100;
        page := page + 1;
      };
      digest := mix(digest, dangling);
      round := round + 1;
    };
    page := 0;
    while (page < 768) {
      digest := mix(digest, rank_scores[toIndex(page)]);
      page := page + 1;
    };
    crawl := crawl + 1;
  };
  return digest;
};
Prim.debugPrint(debug_show benchmark());
