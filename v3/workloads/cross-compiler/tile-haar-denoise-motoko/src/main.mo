import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Performs three levels of reversible integer Haar lifting and hard-threshold denoising on tiled scanner images.
let image = Prim.Array_init<Int32>(4096, 0);
let lifting = Prim.Array_init<Int32>(64, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var tile : Int32 = 0;
  while (tile < 28) {
    var pos : Int32 = 0;
    while (pos < 4096) {
      var y : Int32 = pos / 64;
      var x : Int32 = pos % 64;
      image[toIndex(pos)] := (x * 13 + y * 17 + (x / 9) * (y / 13) * 71 + tile * 19) % 257 + (x * y * 31 + tile) % 23;
      pos := pos + 1;
    };
    var span : Int32 = 64;
    while (span > 8) {
      var axis : Int32 = 0;
      while (axis < 2) {
        var scan : Int32 = 0;
        while (scan < span) {
          var starting : Int32 = scan * 64;
          var stride : Int32 = 1;
          if (axis == 1) {
            starting := scan;
            stride := 64;
          };
          var pair : Int32 = 0;
          var half : Int32 = span / 2;
          while (pair < half) {
            var p : Int32 = starting + pair * 2 * stride;
            var a : Int32 = image[toIndex(p)];
            var d : Int32 = image[toIndex(p + stride)] - a;
            lifting[toIndex(pair)] := a + d / 2;
            lifting[toIndex(pair + half)] := d;
            pair := pair + 1;
          };
          var pixel : Int32 = 0;
          while (pixel < span) {
            image[toIndex(starting + pixel * stride)] := lifting[toIndex(pixel)];
            pixel := pixel + 1;
          };
          scan := scan + 1;
        };
        axis := axis + 1;
      };
      span := span / 2;
    };
    pos := 0;
    while (pos < 4096) {
      if (pos / 64 >= 8 or pos % 64 >= 8) {
        var detail : Int32 = image[toIndex(pos)];
        if (detail > -13 and detail < 13) {
          image[toIndex(pos)] := 0;
        };
      };
      pos := pos + 1;
    };
    span := 16;
    while (span <= 64) {
      var axis : Int32 = 0;
      while (axis < 2) {
        var scan : Int32 = 0;
        while (scan < span) {
          var starting : Int32 = scan;
          var stride : Int32 = 64;
          if (axis == 1) {
            starting := scan * 64;
            stride := 1;
          };
          var pair : Int32 = 0;
          var half : Int32 = span / 2;
          while (pair < half) {
            var avg : Int32 = image[toIndex(starting + pair * stride)];
            var d : Int32 = image[toIndex(starting + (pair + half) * stride)];
            var a : Int32 = avg - d / 2;
            lifting[toIndex(2 * pair)] := a;
            lifting[toIndex(2 * pair + 1)] := a + d;
            pair := pair + 1;
          };
          var pixel : Int32 = 0;
          while (pixel < span) {
            image[toIndex(starting + pixel * stride)] := lifting[toIndex(pixel)];
            pixel := pixel + 1;
          };
          scan := scan + 1;
        };
        axis := axis + 1;
      };
      span := span * 2;
    };
    pos := 0;
    while (pos < 4096) {
      digest := mix(digest, image[toIndex(pos)] + 1024);
      pos := pos + 1;
    };
    tile := tile + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
