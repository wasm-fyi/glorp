import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Decimates multi-channel recording segments with an integer polyphase FIR and a soft output limiter.
let signal_block = Prim.Array_init<Int32>(4128, 0);
let filter_tap = Prim.Array_init<Int32>(32, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var track : Int32 = 0;
  while (track < 30) {
    var slot : Int32 = 0;
    while (slot < 32) {
      var distance : Int32 = slot;
      if (slot >= 16) {
        distance := 31 - slot;
      };
      var coefficient : Int32 = distance * (distance + 1);
      if (distance % 6 < 3 and distance < 12) {
        coefficient := 0 - coefficient;
      };
      filter_tap[toIndex(slot)] := coefficient;
      signal_block[toIndex(slot)] := 0;
      slot := slot + 1;
    };
    var i : Int32 = 0;
    while (i < 4096) {
      var phase : Int32 = (i * (31 + track % 11)) % 1024;
      if (phase >= 512) {
        phase := 1023 - phase;
      };
      var overtone : Int32 = (i * (47 + track % 13) + (i / 79) * 17) % 576;
      if (overtone >= 288) {
        overtone := 575 - overtone;
      };
      signal_block[toIndex(i + 32)] := (phase - 256) * 31 + (overtone - 144) * 13 + (i * 157 + track * 13) % 89;
      i := i + 1;
    };
    var current : Int32 = 0;
    while (current < 4096) {
      var phase : Int32 = 0;
      var filtered : Int32 = 0;
      while (phase < 4) {
        slot := phase;
        var partial : Int32 = 0;
        while (slot < 32) {
          partial := partial + filter_tap[toIndex(slot)] * signal_block[toIndex(current + 32 - slot)];
          slot := slot + 4;
        };
        filtered := filtered + partial;
        phase := phase + 1;
      };
      var sample : Int32 = filtered / 256;
      if (sample > 16000) {
        var excess : Int32 = sample - 16000;
        sample := 16000 + excess / 4;
      } else if (sample < -16000) {
        var excess : Int32 = sample + 16000;
        sample := -16000 + excess / 4;
      };
      digest := mix(digest, sample + 65536);
      current := current + 4;
    };
    track := track + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
