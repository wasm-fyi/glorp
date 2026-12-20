import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Resamples irregular encoder readings using monotone cubic interpolation and tracks acceleration changes.
let timestamps = Prim.Array_init<Int32>(192, 0);
let positions = Prim.Array_init<Int32>(192, 0);
let tangent = Prim.Array_init<Int32>(192, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var shaft : Int32 = 0;
  while (shaft < 36) {
    var tick : Int32 = 0;
    var value : Int32 = 2048;
    var point : Int32 = 0;
    while (point < 192) {
      tick := tick + 4 + (point * 41 + shaft * 29 + (point / 17) * 11) % 17;
      var speed : Int32 = (point * 17 + shaft * 31 + (point / 23) * 7) % 71 - 30;
      value := value + speed;
      timestamps[toIndex(point)] := tick;
      positions[toIndex(point)] := value;
      tangent[toIndex(point)] := 0;
      point := point + 1;
    };
    point := 1;
    while (point < 191) {
      var left : Int32 = positions[toIndex(point)] - positions[toIndex(point - 1)];
      var right : Int32 = positions[toIndex(point + 1)] - positions[toIndex(point)];
      if (left * right > 0) {
        var dtl : Int32 = timestamps[toIndex(point)] - timestamps[toIndex(point - 1)];
        var dtr : Int32 = timestamps[toIndex(point + 1)] - timestamps[toIndex(point)];
        tangent[toIndex(point)] := (left + right) * 64 / (dtl + dtr);
        var low : Int32 = left * 64 / dtl;
        var high : Int32 = right * 64 / dtr;
        if (low < 0) {
          low := 0 - low;
        };
        if (high < 0) {
          high := 0 - high;
        };
        if (high < low) {
          low := high;
        };
        if (tangent[toIndex(point)] > 2 * low) {
          tangent[toIndex(point)] := 2 * low;
        };
        if (tangent[toIndex(point)] < 0 - 2 * low) {
          tangent[toIndex(point)] := 0 - 2 * low;
        };
      };
      point := point + 1;
    };
    var span : Int32 = 0;
    var filtered : Int32 = positions[toIndex(0)];
    var previous : Int32 = positions[toIndex(0)];
    var last_slope : Int32 = 0;
    tick := timestamps[toIndex(0)];
    while (tick < timestamps[toIndex(191)]) {
      while (timestamps[toIndex(span + 1)] <= tick) {
        span := span + 1;
      };
      var interval : Int32 = timestamps[toIndex(span + 1)] - timestamps[toIndex(span)];
      var offset : Int32 = (tick - timestamps[toIndex(span)]) * 64 / interval;
      var t2 : Int32 = offset * offset / 64;
      var t3 : Int32 = t2 * offset / 64;
      var a : Int32 = 2 * t3 - 3 * t2 + 64;
      var b : Int32 = t3 - 2 * t2 + offset;
      var c : Int32 = 3 * t2 - 2 * t3;
      var d : Int32 = t3 - t2;
      var left_slope : Int32 = tangent[toIndex(span)] * interval / 64;
      var right_slope : Int32 = tangent[toIndex(span + 1)] * interval / 64;
      value := (a * positions[toIndex(span)] + b * left_slope + c * positions[toIndex(span + 1)] + d * right_slope) / 64;
      filtered := (3 * filtered + value) / 4;
      var slope : Int32 = filtered - previous;
      var acceleration : Int32 = slope - last_slope;
      digest := mix(digest, 8192 + filtered * 2 + acceleration);
      previous := filtered;
      last_slope := slope;
      tick := tick + 3;
    };
    shaft := shaft + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
