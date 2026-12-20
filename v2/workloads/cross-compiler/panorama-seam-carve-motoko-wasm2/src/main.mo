import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Removes six minimum-energy vertical seams from each of eight grayscale panoramas.
let pixels = Prim.Array_init<Int32>(5120, 0);
let costs = Prim.Array_init<Int32>(5120, 0);
let parents = Prim.Array_init<Int32>(5120, 0);
let seam = Prim.Array_init<Int32>(64, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var frame : Int32 = 0;
  while (frame < 8) {
    var y : Int32 = 0;
    while (y < 64) {
      var x : Int32 = 0;
      while (x < 80) {
        pixels[toIndex(y * 80 + x)] := (x * x + y * 31 + x * y * 3 + (x / 11) * (y / 9) * 17 + frame * (101 + x)) % 256;
        x := x + 1;
      };
      y := y + 1;
    };
    var width : Int32 = 80;
    while (width > 74) {
      y := 0;
      while (y < 64) {
        var x : Int32 = 0;
        while (x < width) {
          var p : Int32 = y * 80 + x;
          var l : Int32 = p;
          var r : Int32 = p;
          var u : Int32 = p;
          var d : Int32 = p;
          if (x > 0) {
            l := p - 1;
          };
          if (x + 1 < width) {
            r := p + 1;
          };
          if (y > 0) {
            u := p - 80;
          };
          if (y < 63) {
            d := p + 80;
          };
          var gx : Int32 = pixels[toIndex(r)] - pixels[toIndex(l)];
          var gy : Int32 = pixels[toIndex(d)] - pixels[toIndex(u)];
          var energy : Int32 = gx * gx + gy * gy;
          var parent : Int32 = x;
          if (y > 0) {
            if (x > 0) {
              parent := x - 1;
            };
            if (costs[toIndex(u)] < costs[toIndex(y * 80 - 80 + parent)]) {
              parent := x;
            };
            if (x + 1 < width) {
              if (costs[toIndex(u + 1)] < costs[toIndex(y * 80 - 80 + parent)]) {
                parent := x + 1;
              };
            };
            energy := energy + costs[toIndex(y * 80 - 80 + parent)];
          };
          costs[toIndex(p)] := energy;
          parents[toIndex(p)] := parent;
          x := x + 1;
        };
        y := y + 1;
      };
      var best : Int32 = 0;
      var candidate : Int32 = 1;
      while (candidate < width) {
        if (costs[toIndex(5040 + candidate)] < costs[toIndex(5040 + best)]) {
          best := candidate;
        };
        candidate := candidate + 1;
      };
      digest := mix(digest, costs[toIndex(5040 + best)] % 16777213);
      y := 64;
      while (y > 0) {
        y := y - 1;
        seam[toIndex(y)] := best;
        best := parents[toIndex(y * 80 + best)];
      };
      y := 0;
      while (y < 64) {
        var x : Int32 = seam[toIndex(y)];
        digest := mix(digest, x);
        while (x + 1 < width) {
          pixels[toIndex(y * 80 + x)] := pixels[toIndex(y * 80 + x + 1)];
          x := x + 1;
        };
        y := y + 1;
      };
      width := width - 1;
    };
    y := 0;
    while (y < 64) {
      var x : Int32 = 0;
      while (x < width) {
        digest := mix(digest, pixels[toIndex(y * 80 + x)]);
        x := x + 1;
      };
      y := y + 1;
    };
    frame := frame + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
