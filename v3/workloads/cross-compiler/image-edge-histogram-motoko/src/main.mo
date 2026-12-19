import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Sobel gradients, non-maximum suppression and orientation histograms.
let pixels = Prim.Array_init<Int32>(12288, 0);
let gradient = Prim.Array_init<Int32>(12288, 0);
let orientation = Prim.Array_init<Int32>(12288, 0);
let histogram = Prim.Array_init<Int32>(192, 0);
func absolute(x : Int32) : Int32 {
  if (x < 0) {
    return -x;
  };
  return x;
};
func histogramChecksum() : Int32 {
  var digest : Int32 = 17;
  var frame : Int32 = 0;
  while (frame < 14) {
    var i : Int32 = 0;
    while (i < 12288) {
      var x : Int32 = i % 128;
      var y : Int32 = i / 128;
      pixels[toIndex(i)] := (x * x + y * 9 + frame * 21 + (x / 23) * (y / 14) * 71) % 256;
      gradient[toIndex(i)] := 0;
      i := i + 1;
    };
    i := 0;
    while (i < 192) {
      histogram[toIndex(i)] := 0;
      i := i + 1;
    };
    var y : Int32 = 1;
    while (y < 95) {
      var x : Int32 = 1;
      while (x < 127) {
        var p : Int32 = y * 128 + x;
        var a : Int32 = pixels[toIndex(p - 129)];
        var b : Int32 = pixels[toIndex(p - 128)];
        var c : Int32 = pixels[toIndex(p - 127)];
        var d : Int32 = pixels[toIndex(p - 1)];
        var f : Int32 = pixels[toIndex(p + 1)];
        var g : Int32 = pixels[toIndex(p + 127)];
        var h : Int32 = pixels[toIndex(p + 128)];
        var j : Int32 = pixels[toIndex(p + 129)];
        var gx : Int32 = c + 2 * f + j - a - 2 * d - g;
        var gy : Int32 = g + 2 * h + j - a - 2 * b - c;
        var ax : Int32 = absolute(gx);
        var ay : Int32 = absolute(gy);
        var dir : Int32 = 0;
        if (ay * 2 < ax) {
          dir := 0;
        } else if (ax * 2 < ay) {
          dir := 1;
        } else if (gx * gy >= 0) {
          dir := 2;
        } else {
          dir := 3;
        };
        orientation[toIndex(p)] := dir;
        gradient[toIndex(p)] := ax + ay;
        x := x + 1;
      };
      y := y + 1;
    };
    y := 1;
    while (y < 95) {
      var x : Int32 = 1;
      while (x < 127) {
        var p : Int32 = y * 128 + x;
        var dir : Int32 = orientation[toIndex(p)];
        var offset : Int32 = 1;
        if (dir == 1) {
          offset := 128;
        } else if (dir == 2) {
          offset := 129;
        } else if (dir == 3) {
          offset := 127;
        };
        var weight : Int32 = gradient[toIndex(p)];
        if (weight > gradient[toIndex(p - offset)] and weight >= gradient[toIndex(p + offset)]) {
          var bin : Int32 = ((y / 16) * 8 + x / 16) * 4 + dir;
          histogram[toIndex(bin)] := histogram[toIndex(bin)] + weight;
        };
        x := x + 1;
      };
      y := y + 1;
    };
    i := 0;
    while (i < 192) {
      digest := mix(digest, histogram[toIndex(i)]);
      i := i + 1;
    };
    frame := frame + 1;
  };
  return digest;
};
func benchmark() : Int { Prim.int32ToInt(histogramChecksum()) };

Prim.debugPrint(debug_show Prim.abs(benchmark()));
