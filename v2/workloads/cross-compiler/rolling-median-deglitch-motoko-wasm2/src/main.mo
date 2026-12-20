import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Repairs short sensor impulses using two-level rolling histograms and median-centered deviation thresholds.
let window = Prim.Array_init<Int32>(128, 0);
let histogram = Prim.Array_init<Int32>(256, 0);
let buckets = Prim.Array_init<Int32>(16, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var channel : Int32 = 0;
  while (channel < 28) {
    var value : Int32 = 0;
    while (value < 256) {
      histogram[toIndex(value)] := 0;
      value := value + 1;
    };
    var group : Int32 = 0;
    while (group < 16) {
      buckets[toIndex(group)] := 0;
      group := group + 1;
    };
    var sample : Int32 = 0;
    var corrected : Int32 = 0;
    while (sample < 4096) {
      var center : Int32 = 80 + ((sample / 17) * 19 + channel * 17) % 95;
      var reading : Int32 = center + (sample * 97 + channel * 73) % 37 - 18;
      if ((sample * 53 + channel * 47 + (sample / 13) * 19) % 83 < 6) {
        reading := (sample * 97 + channel * 19) % 256;
      };
      var cursor : Int32 = sample % 128;
      var count : Int32 = sample + 1;
      if (sample >= 128) {
        var dropped : Int32 = window[toIndex(cursor)];
        histogram[toIndex(dropped)] := histogram[toIndex(dropped)] - 1;
        group := dropped / 16;
        buckets[toIndex(group)] := buckets[toIndex(group)] - 1;
        count := 128;
      };
      window[toIndex(cursor)] := reading;
      histogram[toIndex(reading)] := histogram[toIndex(reading)] + 1;
      group := reading / 16;
      buckets[toIndex(group)] := buckets[toIndex(group)] + 1;
      var rank : Int32 = (count + 1) / 2;
      group := 0;
      while (rank > buckets[toIndex(group)]) {
        rank := rank - buckets[toIndex(group)];
        group := group + 1;
      };
      var median : Int32 = 16 * group;
      while (rank > histogram[toIndex(median)]) {
        rank := rank - histogram[toIndex(median)];
        median := median + 1;
      };
      var diff : Int32 = reading - median;
      if (diff < 0) {
        diff := 0 - diff;
      };
      if (diff > 43 + channel % 11) {
        corrected := corrected + 1;
        reading := median;
      };
      digest := mix(digest, reading);
      sample := sample + 1;
    };
    digest := mix(digest, corrected);
    channel := channel + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
