import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Evaluates five lossless image row predictors, records residual choices, and reconstructs filtered scanlines.
let original = Prim.Array_init<Int32>(4096, 0);
let residuals = Prim.Array_init<Int32>(4096, 0);
let restored = Prim.Array_init<Int32>(4096, 0);
let modes = Prim.Array_init<Int32>(64, 0);
func image_predictor(mode : Int32, a : Int32, b : Int32, c : Int32) : Int32 {
  var value : Int32 = 0;
  if (mode == 1) {
    value := a;
  } else if (mode == 2) {
    value := b;
  } else if (mode == 3) {
    value := (a + b) / 2;
  } else if (mode == 4) {
    var guess : Int32 = a + b - c;
    var da : Int32 = guess - a;
    var db : Int32 = guess - b;
    var dc : Int32 = guess - c;
    if (da < 0) {
      da := 0 - da;
    };
    if (db < 0) {
      db := 0 - db;
    };
    if (dc < 0) {
      dc := 0 - dc;
    };
    value := c;
    if (da <= db and da <= dc) {
      value := a;
    } else if (db <= dc) {
      value := b;
    };
  };
  return value;
};
func benchmark() : Int {
  var digest : Int32 = 17;
  var frame : Int32 = 0;
  while (frame < 24) {
    var pixel : Int32 = 0;
    while (pixel < 4096) {
      var x : Int32 = pixel % 64;
      var y : Int32 = pixel / 64;
      var pattern : Int32 = (x * 31 + y * 43 + (x / 9) * (y / 7) * 71 + frame * 41) % 256;
      if ((x / 16 + y / 17 + frame) % 3 == 0) {
        pattern := (x * 13 + y * 7 + frame * 17) % 256;
      };
      original[toIndex(pixel)] := pattern;
      pixel := pixel + 1;
    };
    var row : Int32 = 0;
    while (row < 64) {
      var mode : Int32 = 0;
      var chosen : Int32 = 0;
      var winning : Int32 = 100000;
      while (mode < 5) {
        var col : Int32 = 0;
        var cost : Int32 = 0;
        while (col < 64) {
          pixel := row * 64 + col;
          var a : Int32 = 0;
          var b : Int32 = 0;
          var c : Int32 = 0;
          if (col > 0) {
            a := original[toIndex(pixel - 1)];
          };
          if (row > 0) {
            b := original[toIndex(pixel - 64)];
            if (col > 0) {
              c := original[toIndex(pixel - 65)];
            };
          };
          var prediction : Int32 = image_predictor(mode, a, b, c);
          var error_value : Int32 = (original[toIndex(pixel)] - prediction + 256) % 256;
          if (error_value > 127) {
            error_value := 256 - error_value;
          };
          cost := cost + error_value;
          col := col + 1;
        };
        if (cost < winning) {
          winning := cost;
          chosen := mode;
        };
        mode := mode + 1;
      };
      modes[toIndex(row)] := chosen;
      digest := mix(digest, chosen);
      var col : Int32 = 0;
      while (col < 64) {
        pixel := row * 64 + col;
        var a : Int32 = 0;
        var b : Int32 = 0;
        var c : Int32 = 0;
        if (col > 0) {
          a := original[toIndex(pixel - 1)];
        };
        if (row > 0) {
          b := original[toIndex(pixel - 64)];
          if (col > 0) {
            c := original[toIndex(pixel - 65)];
          };
        };
        var prediction : Int32 = image_predictor(chosen, a, b, c);
        residuals[toIndex(pixel)] := (original[toIndex(pixel)] - prediction + 256) % 256;
        col := col + 1;
      };
      row := row + 1;
    };
    pixel := 0;
    while (pixel < 4096) {
      var a : Int32 = 0;
      var b : Int32 = 0;
      var c : Int32 = 0;
      if (pixel % 64 > 0) {
        a := restored[toIndex(pixel - 1)];
      };
      if (pixel >= 64) {
        b := restored[toIndex(pixel - 64)];
        if (pixel % 64 > 0) {
          c := restored[toIndex(pixel - 65)];
        };
      };
      var mode : Int32 = modes[toIndex(pixel / 64)];
      var prediction : Int32 = image_predictor(mode, a, b, c);
      restored[toIndex(pixel)] := (residuals[toIndex(pixel)] + prediction) % 256;
      digest := mix(digest, restored[toIndex(pixel)]);
      pixel := pixel + 1;
    };
    frame := frame + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
