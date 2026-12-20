import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Calibrates thermal scanlines and routes masked hotspots through a separate gain curve before summing energy by sensor band.
let band_exposure = Prim.Array_init<Int32>(16, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var frame : Int32 = 0;
  while (frame < 32) {
    var band : Int32 = 0;
    while (band < 16) {
      band_exposure[toIndex(band)] := 0;
      band := band + 1;
    };
    var sample : Int32 = 0;
    while (sample < 16384) {
      var x : Int32 = sample % 128;
      var y : Int32 = sample / 128;
      var raw_peak : Int32 = (73 * x + 47 * y + 17 * frame + x * y * 3) % 4096;
      var dark : Int32 = 80 + (11 * x + 5 * frame) % 240;
      var gain : Int32 = 4 + (x / 8 + frame) % 7;
      var corrected : Int32 = raw_peak - dark;
      if (corrected < 0) {
        corrected := 0;
      };
      if ((29 * x + 17 * y + 7 * frame) % 119 < 21) {
        corrected := corrected / 4 + 704;
      } else {
        corrected := corrected * gain / 8;
      };
      if (corrected > 4095) {
        corrected := 4095;
      };
      band := x / 8;
      band_exposure[toIndex(band)] := band_exposure[toIndex(band)] + corrected;
      sample := sample + 1;
    };
    band := 0;
    while (band < 16) {
      digest := mix(digest, band_exposure[toIndex(band)]);
      band := band + 1;
    };
    frame := frame + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
