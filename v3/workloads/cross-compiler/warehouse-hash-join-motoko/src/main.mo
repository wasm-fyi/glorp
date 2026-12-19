import Prim "mo:⛔";

func toIndex(n : Int) : Nat { assert n >= 0; Prim.abs(n) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int, value : Int) : Int {
  return (digest * 31 + value) % 16777213;
};

// Build-side chaining and grouped fact/dimension aggregation with duplicate keys.
let heads = Prim.Array_init<Int>(1024, 0);
let links = Prim.Array_init<Int>(3072, 0);
let sku = Prim.Array_init<Int>(3072, 0);
let price = Prim.Array_init<Int>(3072, 0);
let totals = Prim.Array_init<Int>(96, 0);
let counts = Prim.Array_init<Int>(96, 0);
func benchmark() : Int {
  var digest : Int = 17;
  var week : Int = 0;
  while (week < 18) {
    var i : Int = 0;
    while (i < 1024) {
      heads[toIndex(i)] := -1;
      i := i + 1;
    };
    i := 0;
    while (i < 96) {
      totals[toIndex(i)] := 0;
      counts[toIndex(i)] := 0;
      i := i + 1;
    };
    i := 0;
    while (i < 3072) {
      var key : Int = (i * 853 + (i / 9) * 149 + week * 67) % 2707;
      var slot : Int = (key * 677) % 1024;
      sku[toIndex(i)] := key;
      price[toIndex(i)] := (i * 557 + week * 17) % 1909 + 1;
      links[toIndex(i)] := heads[toIndex(slot)];
      heads[toIndex(slot)] := i;
      i := i + 1;
    };
    i := 0;
    while (i < 8192) {
      var key : Int = (i * 619 + (i / 21) * 411 + week * 107) % 3019;
      var quantity : Int = ((i * 17) % 23) + 1;
      var record : Int = heads[toIndex((key * 677) % 1024)];
      var region : Int = (i / 63) % 12;
      while (record >= 0) {
        if (sku[toIndex(record)] == key) {
          var group : Int = region * 8 + (record * 11 + week) % 8;
          totals[toIndex(group)] := totals[toIndex(group)] + price[toIndex(record)] * quantity;
          counts[toIndex(group)] := counts[toIndex(group)] + 1;
        };
        record := links[toIndex(record)];
      };
      i := i + 1;
    };
    i := 0;
    while (i < 96) {
      digest := mix(digest, totals[toIndex(i)]);
      digest := mix(digest, counts[toIndex(i)]);
      i := i + 1;
    };
    week := week + 1;
  };
  return digest;
};
Prim.debugPrint(debug_show Prim.abs(benchmark()));
