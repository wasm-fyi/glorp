import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Reconciles three ordered catalog replicas using revision precedence, deletion tombstones and streamed checksums.
let keys = Prim.Array_init<Int32>(3072, 0);
let clocks = Prim.Array_init<Int32>(3072, 0);
let entries = Prim.Array_init<Int32>(3072, 0);
let heads = Prim.Array_init<Int32>(3, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var shard : Int32 = 0;
  while (shard < 32) {
    var replica : Int32 = 0;
    while (replica < 3) {
      heads[toIndex(replica)] := 0;
      var key : Int32 = 0;
      var index : Int32 = 0;
      while (index < 1024) {
        key := key + (index * 29 + shard * 13 + replica * 7) % 4;
        var offset : Int32 = replica * 1024 + index;
        keys[toIndex(offset)] := key;
        clocks[toIndex(offset)] := 1 + (key * 17 + index * 37 + shard * 13 + replica * 23) % 213;
        entries[toIndex(offset)] := (key * 13 + index * 19 + replica * 31) % 107;
        if ((key + replica * 7 + index) % 11 == 0) {
          entries[toIndex(offset)] := 0;
        };
        index := index + 1;
      };
      replica := replica + 1;
    };
    var pending : Int32 = 1;
    while (pending > 0) {
      var key : Int32 = 8192;
      replica := 0;
      while (replica < 3) {
        var cursor : Int32 = heads[toIndex(replica)];
        if (cursor < 1024) {
          var offset : Int32 = replica * 1024 + cursor;
          if (keys[toIndex(offset)] < key) {
            key := keys[toIndex(offset)];
          };
        };
        replica := replica + 1;
      };
      if (key == 8192) {
        pending := 0;
      } else {
        var winning_clock : Int32 = 0;
        var winning_value : Int32 = 0;
        replica := 0;
        while (replica < 3) {
          var cursor : Int32 = heads[toIndex(replica)];
          var reading : Int32 = 1;
          while (cursor < 1024 and reading > 0) {
            var offset : Int32 = replica * 1024 + cursor;
            if (keys[toIndex(offset)] == key) {
              if (clocks[toIndex(offset)] >= winning_clock) {
                winning_clock := clocks[toIndex(offset)];
                winning_value := entries[toIndex(offset)];
              };
              cursor := cursor + 1;
            } else {
              reading := 0;
            };
          };
          heads[toIndex(replica)] := cursor;
          replica := replica + 1;
        };
        if (winning_value > 0) {
          digest := mix(digest, key);
          digest := mix(digest, winning_clock * 113 + winning_value);
        };
      };
    };
    digest := mix(digest, shard);
    shard := shard + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
