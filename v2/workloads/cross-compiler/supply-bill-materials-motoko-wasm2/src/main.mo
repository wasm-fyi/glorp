import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Expands dependent purchase demand through a multi-tier bill of materials with lot rounding and stock offsets.
let required = Prim.Array_init<Int32>(512, 0);
let stock = Prim.Array_init<Int32>(512, 0);
let ordered = Prim.Array_init<Int32>(512, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var forecast : Int32 = 0;
  while (forecast < 40) {
    var item : Int32 = 0;
    while (item < 512) {
      required[toIndex(item)] := 0;
      if (item > 463) {
        required[toIndex(item)] := 20 + (item * 71 + forecast * 31) % 127;
      };
      stock[toIndex(item)] := (item * 31 + (item / 19) * 17 + forecast * 43) % 93;
      ordered[toIndex(item)] := 0;
      item := item + 1;
    };
    item := 512;
    while (item > 0) {
      item := item - 1;
      var missing : Int32 = required[toIndex(item)] - stock[toIndex(item)];
      if (missing > 0) {
        var lot : Int32 = 3 + (item * 13 + forecast * 11) % 41;
        var amount : Int32 = ((missing + lot - 1) / lot) * lot;
        ordered[toIndex(item)] := amount % 1000003;
        if (item > 0) {
          var requirement : Int32 = 0;
          var count : Int32 = 1 + (item * 97 + forecast * 31) % 5;
          while (requirement < count) {
            var component_id : Int32 = (item * (17 + requirement * 31) + forecast * 19 + (item / 11) * 7) % item;
            var units : Int32 = 1 + (item * 31 + requirement * 7 + forecast) % 5;
            var projected : Int32 = required[toIndex(component_id)] + amount * units;
            if (projected > 8000000) {
              projected := 8000000;
            };
            required[toIndex(component_id)] := projected;
            requirement := requirement + 1;
          };
        };
      };
    };
    item := 0;
    while (item < 512) {
      digest := mix(digest, ordered[toIndex(item)]);
      item := item + 1;
    };
    forecast := forecast + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
