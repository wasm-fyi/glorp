import Prim "mo:⛔";

func toIndex(n : Int) : Nat { assert n >= 0; Prim.abs(n) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int, value : Int) : Int {
  return (digest * 31 + value) % 16777213;
};

// Stable radix ordering and parcel weight reconciliation across 24 distribution centers.
let parcel_keys = Prim.Array_init<Int>(2048, 0);
let parcel_weights = Prim.Array_init<Int>(2048, 0);
let sorted_keys = Prim.Array_init<Int>(2048, 0);
let sorted_weights = Prim.Array_init<Int>(2048, 0);
let buckets = Prim.Array_init<Int>(32, 0);
func benchmark() : Int {
  var digest : Int = 17;
  var depot : Int = 0;
  while (depot < 24) {
    var i : Int = 0;
    while (i < 2048) {
      var destination : Int = (i * i + depot * 13 + (i / 19) * 17) % 113;
      var service : Int = (i * 13 + depot * 7 + i / 37) % 6;
      parcel_keys[toIndex(i)] := 128 * service + destination;
      parcel_weights[toIndex(i)] := (i * 31 + (i / 13) * 17 + depot * 13) % 983 + 17;
      i := i + 1;
    };
    var radix : Int = 1;
    while (radix <= 32) {
      var bucket : Int = 0;
      while (bucket < 32) {
        buckets[toIndex(bucket)] := 0;
        bucket := bucket + 1;
      };
      i := 0;
      while (i < 2048) {
        bucket := (parcel_keys[toIndex(i)] / radix) % 32;
        buckets[toIndex(bucket)] := buckets[toIndex(bucket)] + 1;
        i := i + 1;
      };
      bucket := 0;
      var offset : Int = 0;
      while (bucket < 32) {
        var count : Int = buckets[toIndex(bucket)];
        buckets[toIndex(bucket)] := offset;
        offset := offset + count;
        bucket := bucket + 1;
      };
      i := 0;
      while (i < 2048) {
        bucket := (parcel_keys[toIndex(i)] / radix) % 32;
        offset := buckets[toIndex(bucket)];
        sorted_keys[toIndex(offset)] := parcel_keys[toIndex(i)];
        sorted_weights[toIndex(offset)] := parcel_weights[toIndex(i)];
        buckets[toIndex(bucket)] := offset + 1;
        i := i + 1;
      };
      i := 0;
      while (i < 2048) {
        parcel_keys[toIndex(i)] := sorted_keys[toIndex(i)];
        parcel_weights[toIndex(i)] := sorted_weights[toIndex(i)];
        i := i + 1;
      };
      radix := radix * 32;
    };
    var weight : Int = 0;
    var prev : Int = parcel_keys[toIndex(0)];
    i := 0;
    while (i < 2048) {
      var key : Int = parcel_keys[toIndex(i)];
      if (key != prev) {
        digest := mix(digest, prev);
        digest := mix(digest, weight);
        weight := 0;
        prev := key;
      };
      weight := weight + parcel_weights[toIndex(i)];
      digest := mix(digest, parcel_weights[toIndex(i)]);
      i := i + 1;
    };
    digest := mix(digest, prev);
    digest := mix(digest, weight);
    depot := depot + 1;
  };
  return digest;
};
Prim.debugPrint(debug_show benchmark());
