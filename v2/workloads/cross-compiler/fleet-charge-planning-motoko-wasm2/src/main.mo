import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity.
let energy = Prim.Array_init<Int32>(192, 0);
let price = Prim.Array_init<Int32>(193, 0);
let cheaper = Prim.Array_init<Int32>(193, 0);
let station_stack = Prim.Array_init<Int32>(193, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var route : Int32 = 0;
  while (route < 32) {
    var i : Int32 = 0;
    var capacity : Int32 = 30 + route % 11;
    while (i < 192) {
      energy[toIndex(i)] := 2 + (i * 17 + route * 11 + (i / 9) * 23) % 13;
      price[toIndex(i)] := 3 + (i * 31 + route * 23 + (i / 11) * 17) % 113;
      i := i + 1;
    };
    price[toIndex(192)] := 0;
    station_stack[toIndex(0)] := 192;
    var used : Int32 = 1;
    i := 192;
    while (i > 0) {
      i := i - 1;
      var dropping : Int32 = 1;
      while (used > 0 and dropping > 0) {
        var ahead : Int32 = station_stack[toIndex(used - 1)];
        if (price[toIndex(ahead)] >= price[toIndex(i)]) {
          used := used - 1;
        } else {
          dropping := 0;
        };
      };
      cheaper[toIndex(i)] := station_stack[toIndex(used - 1)];
      station_stack[toIndex(used)] := i;
      used := used + 1;
    };
    var stored : Int32 = 0;
    var expense : Int32 = 0;
    i := 0;
    while (i < 192) {
      var desired : Int32 = 0;
      var j : Int32 = i;
      while (j < cheaper[toIndex(i)] and desired < capacity) {
        desired := desired + energy[toIndex(j)];
        j := j + 1;
      };
      if (desired > capacity) {
        desired := capacity;
      };
      if (desired > stored) {
        expense := expense + (desired - stored) * price[toIndex(i)];
        stored := desired;
      };
      stored := stored - energy[toIndex(i)];
      i := i + 1;
    };
    digest := mix(digest, expense);
    route := route + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
