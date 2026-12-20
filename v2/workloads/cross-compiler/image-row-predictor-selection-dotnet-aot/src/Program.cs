using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Evaluates five lossless image row predictors, records residual choices, and reconstructs filtered scanlines.
    private static readonly int[] original = new int[4096];
    private static readonly int[] residuals = new int[4096];
    private static readonly int[] restored = new int[4096];
    private static readonly int[] modes = new int[64];
    private static int image_predictor(int mode, int a, int b, int c) {
      var value = 0;
      if (mode == 1) {
        value = a;
      } else if (mode == 2) {
        value = b;
      } else if (mode == 3) {
        value = (a + b) / 2;
      } else if (mode == 4) {
        var guess = a + b - c;
        var da = guess - a;
        var db = guess - b;
        var dc = guess - c;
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
        if (da <= db && da <= dc) {
          value = a;
        } else if (db <= dc) {
          value = b;
        }
      }
      return value;
    }
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var frame = 0;
      while (frame < 24) {
        var pixel = 0;
        while (pixel < 4096) {
          var x = pixel % 64;
          var y = pixel / 64;
          var pattern = (x * 31 + y * 43 + (x / 9) * (y / 7) * 71 + frame * 41) % 256;
          if ((x / 16 + y / 17 + frame) % 3 == 0) {
            pattern = (x * 13 + y * 7 + frame * 17) % 256;
          }
          original[pixel] = pattern;
          pixel = pixel + 1;
        }
        var row = 0;
        while (row < 64) {
          var mode = 0;
          var chosen = 0;
          var winning = 100000;
          while (mode < 5) {
            var col = 0;
            var cost = 0;
            while (col < 64) {
              pixel = row * 64 + col;
              var a = 0;
              var b = 0;
              var c = 0;
              if (col > 0) {
                a = original[pixel - 1];
              }
              if (row > 0) {
                b = original[pixel - 64];
                if (col > 0) {
                  c = original[pixel - 65];
                }
              }
              var prediction = image_predictor(mode, a, b, c);
              var error_value = (original[pixel] - prediction + 256) % 256;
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
          modes[row] = chosen;
          digest = mix(digest, chosen);
          var col_2 = 0;
          while (col_2 < 64) {
            pixel = row * 64 + col_2;
            var a_2 = 0;
            var b_2 = 0;
            var c_2 = 0;
            if (col_2 > 0) {
              a_2 = original[pixel - 1];
            }
            if (row > 0) {
              b_2 = original[pixel - 64];
              if (col_2 > 0) {
                c_2 = original[pixel - 65];
              }
            }
            var prediction_2 = image_predictor(chosen, a_2, b_2, c_2);
            residuals[pixel] = (original[pixel] - prediction_2 + 256) % 256;
            col_2 = col_2 + 1;
          }
          row = row + 1;
        }
        pixel = 0;
        while (pixel < 4096) {
          var a_3 = 0;
          var b_3 = 0;
          var c_3 = 0;
          if (pixel % 64 > 0) {
            a_3 = restored[pixel - 1];
          }
          if (pixel >= 64) {
            b_3 = restored[pixel - 64];
            if (pixel % 64 > 0) {
              c_3 = restored[pixel - 65];
            }
          }
          var mode_2 = modes[pixel / 64];
          var prediction_3 = image_predictor(mode_2, a_3, b_3, c_3);
          restored[pixel] = (residuals[pixel] + prediction_3) % 256;
          digest = mix(digest, restored[pixel]);
          pixel = pixel + 1;
        }
        frame = frame + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
