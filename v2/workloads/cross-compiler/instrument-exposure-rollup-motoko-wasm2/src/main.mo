import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Accumulates optical exposure and saturation counts over masked tiles from a bank of inspection sensors.
let luminance = Prim.Array_init<Int32>(20480, 0);
let usable = Prim.Array_init<Int32>(20480, 0);
let tile_exposure = Prim.Array_init<Int32>(80, 0);
let tile_saturation = Prim.Array_init<Int32>(80, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var frame : Int32 = 0;
  while (frame < 18) {
    var i : Int32 = 0;
    while (i < 20480) {
      var x : Int32 = i % 160;
      var y : Int32 = i / 160;
      luminance[toIndex(i)] := (x * 31 + y * 19 + x * y * 13 + (x / 17) * frame * 47) % 1024;
      var mask_value : Int32 = 1;
      if ((x * 11 + y * 17 + frame * 31) % 73 < 7) {
        mask_value := 0;
      };
      usable[toIndex(i)] := mask_value;
      i := i + 1;
    };
    i := 0;
    while (i < 80) {
      tile_exposure[toIndex(i)] := 0;
      tile_saturation[toIndex(i)] := 0;
      i := i + 1;
    };
    i := 0;
    while (i < 20480) {
      var x : Int32 = i % 160;
      var y : Int32 = i / 160;
      var tile : Int32 = (x / 16) + 10 * (y / 16);
      var reading : Int32 = luminance[toIndex(i)];
      tile_exposure[toIndex(tile)] := tile_exposure[toIndex(tile)] + reading * usable[toIndex(i)];
      if (reading >= 984 and usable[toIndex(i)] > 0) {
        tile_saturation[toIndex(tile)] := tile_saturation[toIndex(tile)] + 1;
      };
      i := i + 1;
    };
    i := 0;
    while (i < 80) {
      digest := mix(digest, tile_exposure[toIndex(i)]);
      digest := mix(digest, tile_saturation[toIndex(i)]);
      i := i + 1;
    };
    frame := frame + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
