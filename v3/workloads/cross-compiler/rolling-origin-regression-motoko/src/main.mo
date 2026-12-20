import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Fits rolling fixed-point sensor calibration lines, predicting each incoming sample before updating the window.
let past_input = Prim.Array_init<Int32>(89, 0);
let past_output = Prim.Array_init<Int32>(89, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var channel : Int32 = 0;
  while (channel < 32) {
    var n : Int32 = 0;
    var slot : Int32 = 0;
    var sx : Int32 = 0;
    var sy : Int32 = 0;
    var sxx : Int32 = 0;
    var sxy : Int32 = 0;
    var t : Int32 = 0;
    while (t < 8192) {
      var input_value : Int32 = (t * 37 + channel * 13 + (t / 41) * 17) % 128;
      var response : Int32 = 160 + input_value * (4 + (t / 641 + channel) % 5) + (t * 113 + channel * 31) % 61;
      if (n > 4) {
        var variance : Int32 = n * sxx - sx * sx;
        var covariance : Int32 = n * sxy - sx * sy;
        var slope : Int32 = 0;
        if (variance > 0) {
          slope := (4 * covariance) / variance;
        };
        var center : Int32 = sy / n;
        var origin : Int32 = sx / n;
        var forecast : Int32 = center + (slope * (input_value - origin)) / 4;
        var deviation : Int32 = response - forecast;
        if (deviation < 0) {
          deviation := 0 - deviation;
        };
        digest := mix(digest, deviation * 31 + 4 * forecast + 8192);
      };
      if (n == 89) {
        var old_x : Int32 = past_input[toIndex(slot)];
        var old_y : Int32 = past_output[toIndex(slot)];
        sx := sx - old_x;
        sy := sy - old_y;
        sxx := sxx - old_x * old_x;
        sxy := sxy - old_x * old_y;
      } else {
        n := n + 1;
      };
      past_input[toIndex(slot)] := input_value;
      past_output[toIndex(slot)] := response;
      sx := sx + input_value;
      sy := sy + response;
      sxx := sxx + input_value * input_value;
      sxy := sxy + input_value * response;
      slot := (slot + 1) % 89;
      t := t + 1;
    };
    channel := channel + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
