import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Detects heavy-selling catalog items with a bounded Misra-Gries candidate set and an exact reconciliation pass.
let keys = Prim.Array_init<Int32>(15, 0);
let scores = Prim.Array_init<Int32>(15, 0);
let exact = Prim.Array_init<Int32>(15, 0);
let orders = Prim.Array_init<Int32>(19200, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var market : Int32 = 0;
  while (market < 24) {
    var slot : Int32 = 0;
    while (slot < 15) {
      keys[toIndex(slot)] := 0;
      scores[toIndex(slot)] := 0;
      exact[toIndex(slot)] := 0;
      slot := slot + 1;
    };
    var order : Int32 = 0;
    while (order < 19200) {
      var sku : Int32 = (order * 83 + (order / 91) * 31 + market * 37) % 8192;
      var channel : Int32 = (order * 31 + (order / 41) * 9 + market * 11) % 89;
      if (channel < 35) {
        sku := (market * 11 + channel % 3 * 79) % 8192;
      } else if (channel < 51) {
        sku := (market * 13 + channel % 5 * 7) % 8192;
      };
      orders[toIndex(order)] := sku;
      var vacancy : Int32 = 15;
      var match_slot : Int32 = 15;
      slot := 0;
      while (slot < 15) {
        if (scores[toIndex(slot)] == 0 and vacancy == 15) {
          vacancy := slot;
        };
        if (scores[toIndex(slot)] > 0 and keys[toIndex(slot)] == sku) {
          match_slot := slot;
        };
        slot := slot + 1;
      };
      if (match_slot < 15) {
        scores[toIndex(match_slot)] := scores[toIndex(match_slot)] + 1;
      } else if (vacancy < 15) {
        scores[toIndex(vacancy)] := 1;
        keys[toIndex(vacancy)] := sku;
      } else {
        slot := 0;
        while (slot < 15) {
          scores[toIndex(slot)] := scores[toIndex(slot)] - 1;
          slot := slot + 1;
        };
      };
      order := order + 1;
    };
    order := 0;
    while (order < 19200) {
      slot := 0;
      while (slot < 15) {
        if (scores[toIndex(slot)] > 0 and keys[toIndex(slot)] == orders[toIndex(order)]) {
          exact[toIndex(slot)] := exact[toIndex(slot)] + 1;
        };
        slot := slot + 1;
      };
      order := order + 1;
    };
    var cutoff : Int32 = 0;
    var emitted : Int32 = 1;
    while (emitted > 0) {
      var winner : Int32 = 8192;
      var count : Int32 = 0;
      slot := 0;
      while (slot < 15) {
        if (exact[toIndex(slot)] > 1200 and keys[toIndex(slot)] >= cutoff and keys[toIndex(slot)] < winner) {
          winner := keys[toIndex(slot)];
          count := exact[toIndex(slot)];
        };
        slot := slot + 1;
      };
      if (winner < 8192) {
        digest := mix(digest, winner);
        digest := mix(digest, count);
        cutoff := winner + 1;
      } else {
        emitted := 0;
      };
    };
    digest := mix(digest, market);
    market := market + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
