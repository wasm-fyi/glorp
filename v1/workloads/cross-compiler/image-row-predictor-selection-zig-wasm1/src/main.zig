var original: [4096]i32 = @splat(0);
var residuals: [4096]i32 = @splat(0);
var restored: [4096]i32 = @splat(0);
var modes: [64]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Evaluates five lossless image row predictors, records residual choices, and reconstructs filtered scanlines.
fn image_predictor(mode: i32, a: i32, b: i32, c: i32) i32 {
  var value: i32 = 0;
  if (mode == 1) {
    value = a;
  } else if (mode == 2) {
    value = b;
  } else if (mode == 3) {
    value = @divTrunc((a + b), 2);
  } else if (mode == 4) {
    const guess: i32 = (a + b) - c;
    var da: i32 = guess - a;
    var db: i32 = guess - b;
    var dc: i32 = guess - c;
    if (da < 0) {
      da = 0 - da;
    }
    if (db < 0) {
      db = 0 - db;
    }
    if (dc < 0) {
      dc = 0 - dc;
    }
    value = c;
    if ((da <= db and da <= dc)) {
      value = a;
    } else if (db <= dc) {
      value = b;
    }
  }
  return value;
}
export fn benchmark() i32 {
  var digest: i32 = 17;
  var frame: i32 = 0;
  while (frame < 24) {
    var pixel: i32 = 0;
    while (pixel < 4096) {
      const x: i32 = @rem(pixel, 64);
      const y: i32 = @divTrunc(pixel, 64);
      var pattern: i32 = @rem(((((x * 31) + (y * 43)) + ((@divTrunc(x, 9) * @divTrunc(y, 7)) * 71)) + (frame * 41)), 256);
      if (@rem(((@divTrunc(x, 16) + @divTrunc(y, 17)) + frame), 3) == 0) {
        pattern = @rem((((x * 13) + (y * 7)) + (frame * 17)), 256);
      }
      original[@intCast(pixel)] = pattern;
      pixel = pixel + 1;
    }
    var row: i32 = 0;
    while (row < 64) {
      var mode: i32 = 0;
      var chosen: i32 = 0;
      var winning: i32 = 100000;
      while (mode < 5) {
        var col: i32 = 0;
        var cost: i32 = 0;
        while (col < 64) {
          pixel = (row * 64) + col;
          var a: i32 = 0;
          var b: i32 = 0;
          var c: i32 = 0;
          if (col > 0) {
            a = original[@intCast((pixel - 1))];
          }
          if (row > 0) {
            b = original[@intCast((pixel - 64))];
            if (col > 0) {
              c = original[@intCast((pixel - 65))];
            }
          }
          const prediction: i32 = image_predictor(mode, a, b, c);
          var error_value: i32 = @rem(((original[@intCast(pixel)] - prediction) + 256), 256);
          if (error_value > 127) {
            error_value = 256 - error_value;
          }
          cost = cost + error_value;
          col = col + 1;
        }
        if (cost < winning) {
          winning = cost;
          chosen = mode;
        }
        mode = mode + 1;
      }
      modes[@intCast(row)] = chosen;
      digest = mix(digest, chosen);
      var col: i32 = 0;
      while (col < 64) {
        pixel = (row * 64) + col;
        var a: i32 = 0;
        var b: i32 = 0;
        var c: i32 = 0;
        if (col > 0) {
          a = original[@intCast((pixel - 1))];
        }
        if (row > 0) {
          b = original[@intCast((pixel - 64))];
          if (col > 0) {
            c = original[@intCast((pixel - 65))];
          }
        }
        const prediction: i32 = image_predictor(chosen, a, b, c);
        residuals[@intCast(pixel)] = @rem(((original[@intCast(pixel)] - prediction) + 256), 256);
        col = col + 1;
      }
      row = row + 1;
    }
    pixel = 0;
    while (pixel < 4096) {
      var a: i32 = 0;
      var b: i32 = 0;
      var c: i32 = 0;
      if (@rem(pixel, 64) > 0) {
        a = restored[@intCast((pixel - 1))];
      }
      if (pixel >= 64) {
        b = restored[@intCast((pixel - 64))];
        if (@rem(pixel, 64) > 0) {
          c = restored[@intCast((pixel - 65))];
        }
      }
      const mode: i32 = modes[@intCast(@divTrunc(pixel, 64))];
      const prediction: i32 = image_predictor(mode, a, b, c);
      restored[@intCast(pixel)] = @rem((residuals[@intCast(pixel)] + prediction), 256);
      digest = mix(digest, restored[@intCast(pixel)]);
      pixel = pixel + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
