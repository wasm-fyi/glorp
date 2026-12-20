import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Builds an item co-occurrence index for basket data and selects top related items for each stocked product.
let cooccurrence = Prim.Array_init<Int32>(16384, 0);
let basket = Prim.Array_init<Int32>(12, 0);
let priority = Prim.Array_init<Int32>(128, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var period : Int32 = 0;
  while (period < 22) {
    var pos : Int32 = 0;
    while (pos < 16384) {
      cooccurrence[toIndex(pos)] := 0;
      pos := pos + 1;
    };
    var transaction : Int32 = 0;
    while (transaction < 640) {
      var count : Int32 = 4 + (transaction * 19 + period * 31) % 9;
      var item : Int32 = 0;
      while (item < count) {
        var family : Int32 = (transaction * 71 + (transaction / 17) * 13 + period * 41) % 16;
        basket[toIndex(item)] := family * 8 + (transaction * (7 + item) + (item / 3) * 13 + period * 19) % 8;
        if (item % 4 == 0) {
          basket[toIndex(item)] := (transaction * 97 + item * 71 + period * 19) % 128;
        };
        item := item + 1;
      };
      item := 0;
      while (item < count) {
        var first : Int32 = basket[toIndex(item)];
        var next : Int32 = item + 1;
        while (next < count) {
          var second : Int32 = basket[toIndex(next)];
          if (first != second) {
            pos := first * 128 + second;
            cooccurrence[toIndex(pos)] := cooccurrence[toIndex(pos)] + 1;
            pos := second * 128 + first;
            cooccurrence[toIndex(pos)] := cooccurrence[toIndex(pos)] + 1;
          };
          next := next + 1;
        };
        item := item + 1;
      };
      transaction := transaction + 1;
    };
    var sku : Int32 = 0;
    while (sku < 128) {
      var other : Int32 = 0;
      while (other < 128) {
        priority[toIndex(other)] := cooccurrence[toIndex(sku * 128 + other)];
        other := other + 1;
      };
      var index : Int32 = 0;
      while (index < 6) {
        var selected : Int32 = 0;
        other := 1;
        while (other < 128) {
          if (priority[toIndex(other)] > priority[toIndex(selected)]) {
            selected := other;
          };
          other := other + 1;
        };
        digest := mix(digest, selected);
        digest := mix(digest, priority[toIndex(selected)]);
        priority[toIndex(selected)] := -1;
        index := index + 1;
      };
      sku := sku + 1;
    };
    period := period + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
