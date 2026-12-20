import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Builds two image mip levels and evaluates subpixel bilinear samples along deterministic camera paths.
let texels = Prim.Array_init<Int32>(4096, 0);
let mip_one = Prim.Array_init<Int32>(1024, 0);
let mip_two = Prim.Array_init<Int32>(256, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var mip_case : Int32 = 0;
  while (mip_case < 28) {
    var pos : Int32 = 0;
    while (pos < 4096) {
      var x : Int32 = pos % 64;
      var y : Int32 = pos / 64;
      texels[toIndex(pos)] := (x * 73 + y * 43 + mip_case * 29 + (x / 9) * (y / 5) * 67) % 256;
      pos := pos + 1;
    };
    pos := 0;
    while (pos < 1024) {
      var base : Int32 = (pos / 32) * 128 + (pos % 32) * 2;
      mip_one[toIndex(pos)] := (texels[toIndex(base)] + texels[toIndex(base + 1)] + texels[toIndex(base + 64)] + texels[toIndex(base + 65)] + 2) / 4;
      pos := pos + 1;
    };
    pos := 0;
    while (pos < 256) {
      var base : Int32 = (pos / 16) * 64 + (pos % 16) * 2;
      mip_two[toIndex(pos)] := (mip_one[toIndex(base)] + mip_one[toIndex(base + 1)] + mip_one[toIndex(base + 32)] + mip_one[toIndex(base + 33)] + 2) / 4;
      pos := pos + 1;
    };
    var sample : Int32 = 0;
    while (sample < 8192) {
      var x_fp : Int32 = (sample * (97 + mip_case % 11) + (sample / 37) * 71 + mip_case * 19) % 4096;
      var y_fp : Int32 = (sample * (59 + mip_case % 17) + (sample / 23) * 131 + mip_case * 37) % 4096;
      var level : Int32 = (sample * 13 + mip_case * 7 + (sample / 89) * 31) % 3;
      var band : Int32 = 64;
      if (level == 1) {
        band := 32;
      } else if (level == 2) {
        band := 16;
      };
      var scale : Int32 = 64 / band;
      x_fp := x_fp / scale;
      y_fp := y_fp / scale;
      var x : Int32 = x_fp / 64;
      var y : Int32 = y_fp / 64;
      var xf : Int32 = x_fp % 64;
      var yf : Int32 = y_fp % 64;
      var r : Int32 = (x + 1) % band;
      var b : Int32 = (y + 1) % band;
      var a00 : Int32 = 0;
      var a01 : Int32 = 0;
      var a10 : Int32 = 0;
      var a11 : Int32 = 0;
      if (level == 0) {
        a00 := texels[toIndex(y * band + x)];
        a01 := texels[toIndex(y * band + r)];
        a10 := texels[toIndex(b * band + x)];
        a11 := texels[toIndex(b * band + r)];
      } else if (level == 1) {
        a00 := mip_one[toIndex(y * band + x)];
        a01 := mip_one[toIndex(y * band + r)];
        a10 := mip_one[toIndex(b * band + x)];
        a11 := mip_one[toIndex(b * band + r)];
      } else {
        a00 := mip_two[toIndex(y * band + x)];
        a01 := mip_two[toIndex(y * band + r)];
        a10 := mip_two[toIndex(b * band + x)];
        a11 := mip_two[toIndex(b * band + r)];
      };
      var top : Int32 = a00 * (64 - xf) + a01 * xf;
      var bottom : Int32 = a10 * (64 - xf) + a11 * xf;
      var value : Int32 = (top * (64 - yf) + bottom * yf + 2048) / 4096;
      digest := mix(digest, value);
      sample := sample + 1;
    };
    mip_case := mip_case + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
