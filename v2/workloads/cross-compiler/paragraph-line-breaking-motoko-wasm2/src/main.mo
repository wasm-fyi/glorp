import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Lays out variable-width paragraphs using cubic raggedness, break penalties and line reconstruction.
let word_width = Prim.Array_init<Int32>(384, 0);
let break_fee = Prim.Array_init<Int32>(384, 0);
let plan_cost = Prim.Array_init<Int32>(385, 0);
let line_stop = Prim.Array_init<Int32>(384, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var document : Int32 = 0;
  while (document < 40) {
    var words : Int32 = 300 + (document * 47) % 85;
    var margin : Int32 = 92 + document % 41;
    var pos : Int32 = 0;
    while (pos < words) {
      word_width[toIndex(pos)] := 2 + (pos * 13 + document * 7 + (pos / 11) * 19) % 19;
      break_fee[toIndex(pos)] := (pos * 19 + document * 17) % 79;
      pos := pos + 1;
    };
    plan_cost[toIndex(words)] := 0;
    pos := words;
    while (pos > 0) {
      pos := pos - 1;
      var width : Int32 = 0;
      var best : Int32 = 100000000;
      var best_end : Int32 = pos + 1;
      var next_pos : Int32 = pos;
      while (next_pos < words and width <= margin) {
        width := width + word_width[toIndex(next_pos)];
        if (width <= margin) {
          var remaining : Int32 = margin - width;
          var fee : Int32 = plan_cost[toIndex(next_pos + 1)];
          if (next_pos + 1 < words) {
            fee := fee + remaining * remaining * remaining + break_fee[toIndex(next_pos)];
          };
          if (fee < best) {
            best := fee;
            best_end := next_pos + 1;
          };
        };
        width := width + 2;
        next_pos := next_pos + 1;
      };
      plan_cost[toIndex(pos)] := best;
      line_stop[toIndex(pos)] := best_end;
    };
    digest := mix(digest, plan_cost[toIndex(0)]);
    pos := 0;
    while (pos < words) {
      var next_pos : Int32 = line_stop[toIndex(pos)];
      digest := mix(digest, next_pos - pos);
      pos := next_pos;
    };
    document := document + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
