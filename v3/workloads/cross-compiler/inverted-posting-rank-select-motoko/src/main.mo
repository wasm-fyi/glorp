import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Updates an inverted posting bitmap and answers offset ranks and selected document positions.
let posting = Prim.Array_init<Int32>(6144, 0);
let block_count = Prim.Array_init<Int32>(96, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var index_id : Int32 = 0;
  while (index_id < 32) {
    var group : Int32 = 0;
    var total : Int32 = 0;
    while (group < 96) {
      block_count[toIndex(group)] := 0;
      var local_pos : Int32 = 0;
      while (local_pos < 64) {
        var doc : Int32 = group * 64 + local_pos;
        var match_id : Int32 = 0;
        if ((doc * 83 + (doc / 17) * 193 + index_id * 71) % 109 < 37) {
          match_id := 1;
        };
        posting[toIndex(doc)] := match_id;
        block_count[toIndex(group)] := block_count[toIndex(group)] + match_id;
        total := total + match_id;
        local_pos := local_pos + 1;
      };
      group := group + 1;
    };
    var query_id : Int32 = 0;
    while (query_id < 3072) {
      var doc : Int32 = (query_id * 193 + (query_id / 71) * 83 + index_id * 137) % 6144;
      group := doc / 64;
      if (query_id % 4 == 1) {
        var difference : Int32 = 1 - 2 * posting[toIndex(doc)];
        posting[toIndex(doc)] := 1 - posting[toIndex(doc)];
        block_count[toIndex(group)] := block_count[toIndex(group)] + difference;
        total := total + difference;
      } else if (query_id % 4 == 2) {
        var wanted : Int32 = 1 + (query_id * 181 + index_id * 173) % total;
        group := 0;
        var advancing : Int32 = 1;
        while (advancing > 0) {
          if (wanted > block_count[toIndex(group)]) {
            wanted := wanted - block_count[toIndex(group)];
            group := group + 1;
          } else {
            advancing := 0;
          };
        };
        doc := group * 64;
        while (wanted > 0) {
          wanted := wanted - posting[toIndex(doc)];
          doc := doc + 1;
        };
        digest := mix(digest, doc - 1);
      } else {
        var earlier : Int32 = 0;
        var rank : Int32 = 0;
        while (earlier < group) {
          rank := rank + block_count[toIndex(earlier)];
          earlier := earlier + 1;
        };
        var cursor : Int32 = group * 64;
        while (cursor < doc) {
          rank := rank + posting[toIndex(cursor)];
          cursor := cursor + 1;
        };
        digest := mix(digest, rank);
      };
      query_id := query_id + 1;
    };
    digest := mix(digest, total);
    index_id := index_id + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
