import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Joins observations across timestamp streams with a sliding keyed window and independent value sums.
let timestamps = Prim.Array_init<Int32>(3072, 0);
let codes = Prim.Array_init<Int32>(3072, 0);
let amounts = Prim.Array_init<Int32>(3072, 0);
let active = Prim.Array_init<Int32>(96, 0);
let total_value = Prim.Array_init<Int32>(96, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var scenario : Int32 = 0;
  while (scenario < 35) {
    var key : Int32 = 0;
    while (key < 96) {
      active[toIndex(key)] := 0;
      total_value[toIndex(key)] := 0;
      key := key + 1;
    };
    var sensor_time : Int32 = 0;
    var item : Int32 = 0;
    while (item < 3072) {
      sensor_time := sensor_time + (item * 17 + scenario * 23 + (item / 19) * 31) % 9;
      timestamps[toIndex(item)] := sensor_time;
      codes[toIndex(item)] := (item * 119 + scenario * 61 + (item / 13) * 31) % 96;
      amounts[toIndex(item)] := 2 + (item * 97 + scenario * 23) % 193;
      item := item + 1;
    };
    var lower : Int32 = 0;
    var upper : Int32 = 0;
    var query_time : Int32 = 0;
    var query_id : Int32 = 0;
    while (query_id < 2048) {
      query_time := query_time + (query_id * 29 + scenario * 47 + (query_id / 17) * 13) % 13;
      var until : Int32 = query_time + 15;
      var after : Int32 = query_time - 35;
      var adding : Int32 = 1;
      while (upper < 3072 and adding > 0) {
        if (timestamps[toIndex(upper)] <= until) {
          key := codes[toIndex(upper)];
          active[toIndex(key)] := active[toIndex(key)] + 1;
          total_value[toIndex(key)] := total_value[toIndex(key)] + amounts[toIndex(upper)];
          upper := upper + 1;
        } else {
          adding := 0;
        };
      };
      var removing : Int32 = 1;
      while (lower < upper and removing > 0) {
        if (timestamps[toIndex(lower)] < after) {
          key := codes[toIndex(lower)];
          active[toIndex(key)] := active[toIndex(key)] - 1;
          total_value[toIndex(key)] := total_value[toIndex(key)] - amounts[toIndex(lower)];
          lower := lower + 1;
        } else {
          removing := 0;
        };
      };
      key := (query_id * 71 + (query_id / 9) * 41 + scenario * 131) % 96;
      digest := mix(digest, active[toIndex(key)]);
      digest := mix(digest, total_value[toIndex(key)]);
      query_id := query_id + 1;
    };
    scenario := scenario + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
