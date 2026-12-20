import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Decodes multiplexed instrument channels and ranks dominant Walsh coefficients over synchronized sample blocks.
let sample_block = Prim.Array_init<Int32>(256, 0);
let power = Prim.Array_init<Int32>(256, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var instrument : Int32 = 0;
  while (instrument < 32) {
    var bin : Int32 = 0;
    while (bin < 256) {
      power[toIndex(bin)] := 0;
      bin := bin + 1;
    };
    var frame : Int32 = 0;
    while (frame < 24) {
      var sample : Int32 = 0;
      while (sample < 256) {
        var carriers : Int32 = 0;
        var lane : Int32 = 1;
        while (lane <= 8) {
          var speaker : Int32 = (instrument * 37 + frame * 11 + lane * 53) % 256;
          var code_sign : Int32 = 1;
          var address : Int32 = sample;
          while (address > 0 and speaker > 0) {
            if (address % 2 == 1 and speaker % 2 == 1) {
              code_sign := 0 - code_sign;
            };
            address := address / 2;
            speaker := speaker / 2;
          };
          carriers := carriers + code_sign * (13 + lane * lane + frame % 7);
          lane := lane + 1;
        };
        sample_block[toIndex(sample)] := carriers + (sample * 31 + instrument * 13 + frame * 17) % 61 - 30;
        sample := sample + 1;
      };
      var stride : Int32 = 1;
      while (stride < 256) {
        var group : Int32 = 0;
        while (group < 256) {
          var item : Int32 = 0;
          while (item < stride) {
            var left : Int32 = group + item;
            var right : Int32 = left + stride;
            var a : Int32 = sample_block[toIndex(left)];
            var b : Int32 = sample_block[toIndex(right)];
            sample_block[toIndex(left)] := a + b;
            sample_block[toIndex(right)] := a - b;
            item := item + 1;
          };
          group := group + stride * 2;
        };
        stride := stride * 2;
      };
      bin := 0;
      while (bin < 256) {
        var coefficient : Int32 = sample_block[toIndex(bin)];
        if (coefficient < 0) {
          coefficient := 0 - coefficient;
        };
        power[toIndex(bin)] := power[toIndex(bin)] + coefficient;
        bin := bin + 1;
      };
      frame := frame + 1;
    };
    var place : Int32 = 0;
    while (place < 12) {
      var best : Int32 = 0;
      bin := 1;
      while (bin < 256) {
        if (power[toIndex(bin)] > power[toIndex(best)]) {
          best := bin;
        };
        bin := bin + 1;
      };
      digest := mix(digest, best);
      digest := mix(digest, power[toIndex(best)]);
      power[toIndex(best)] := 0;
      place := place + 1;
    };
    instrument := instrument + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
