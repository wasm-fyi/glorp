import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps.
let temperatures = Prim.Array_init<Int32>(2304, 0);
let next_temperature = Prim.Array_init<Int32>(2304, 0);
let conductivity = Prim.Array_init<Int32>(2304, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var experiment : Int32 = 0;
  while (experiment < 18) {
    var cell : Int32 = 0;
    while (cell < 2304) {
      var x : Int32 = cell % 48;
      var y : Int32 = cell / 48;
      temperatures[toIndex(cell)] := 1150 + (x * 19 + y * 31 + experiment * 37) % 630;
      conductivity[toIndex(cell)] := 1 + ((x / 7) * (y / 5) + experiment) % 4;
      cell := cell + 1;
    };
    var tick : Int32 = 0;
    while (tick < 32) {
      cell := 0;
      while (cell < 2304) {
        var x : Int32 = cell % 48;
        var y : Int32 = cell / 48;
        var here : Int32 = temperatures[toIndex(cell)];
        var update : Int32 = 0;
        if (x > 0) {
          var conduct : Int32 = conductivity[toIndex(cell)] + conductivity[toIndex(cell - 1)];
          update := update + conduct * (temperatures[toIndex(cell - 1)] - here);
        } else {
          update := update + 3 * (500 - here);
        };
        if (x < 47) {
          var conduct : Int32 = conductivity[toIndex(cell)] + conductivity[toIndex(cell + 1)];
          update := update + conduct * (temperatures[toIndex(cell + 1)] - here);
        } else {
          update := update + 3 * (800 - here);
        };
        if (y > 0) {
          var conduct : Int32 = conductivity[toIndex(cell)] + conductivity[toIndex(cell - 48)];
          update := update + conduct * (temperatures[toIndex(cell - 48)] - here);
        } else {
          update := update + 2 * (3200 + (tick * experiment + x * 31) % 440 - here);
        };
        if (y < 47) {
          var conduct : Int32 = conductivity[toIndex(cell)] + conductivity[toIndex(cell + 48)];
          update := update + conduct * (temperatures[toIndex(cell + 48)] - here);
        } else {
          update := update + 2 * (2940 + (x * experiment + tick * 17) % 390 - here);
        };
        next_temperature[toIndex(cell)] := here + update / 40;
        cell := cell + 1;
      };
      cell := 0;
      while (cell < 2304) {
        temperatures[toIndex(cell)] := next_temperature[toIndex(cell)];
        cell := cell + 1;
      };
      tick := tick + 1;
    };
    cell := 0;
    while (cell < 2304) {
      digest := mix(digest, temperatures[toIndex(cell)]);
      cell := cell + 1;
    };
    experiment := experiment + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
