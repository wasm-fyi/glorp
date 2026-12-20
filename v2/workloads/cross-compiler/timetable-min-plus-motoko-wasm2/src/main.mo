import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Computes minimum interchange costs for every pair of stops across commuter timetable snapshots.
let interchange = Prim.Array_init<Int32>(4096, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var snapshot : Int32 = 0;
  while (snapshot < 16) {
    var pos : Int32 = 0;
    while (pos < 4096) {
      var origin : Int32 = pos / 64;
      var destination : Int32 = pos % 64;
      var weight : Int32 = 8192;
      if (origin == destination) {
        weight := 0;
      } else if ((origin * 17 + destination * 31 + snapshot * 13) % 97 < 10) {
        weight := 1 + (pos * 29 + snapshot * 43) % 149;
      } else if (destination == (origin + 1) % 64) {
        weight := 8 + (origin + snapshot) % 23;
      };
      interchange[toIndex(pos)] := weight;
      pos := pos + 1;
    };
    var via : Int32 = 0;
    while (via < 64) {
      var origin : Int32 = 0;
      while (origin < 64) {
        var first_leg : Int32 = interchange[toIndex(origin * 64 + via)];
        var destination : Int32 = 0;
        while (destination < 64) {
          pos := origin * 64 + destination;
          var cost : Int32 = first_leg + interchange[toIndex(via * 64 + destination)];
          if (cost < interchange[toIndex(pos)]) {
            interchange[toIndex(pos)] := cost;
          };
          destination := destination + 1;
        };
        origin := origin + 1;
      };
      via := via + 1;
    };
    pos := 0;
    while (pos < 4096) {
      digest := mix(digest, interchange[toIndex(pos)]);
      pos := pos + 1;
    };
    snapshot := snapshot + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
