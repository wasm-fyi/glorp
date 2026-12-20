import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Evaluates five lossless image row predictors, records residual choices, and reconstructs filtered scanlines.
  private static final int[] original = new int[4096];
  private static final int[] residuals = new int[4096];
  private static final int[] restored = new int[4096];
  private static final int[] modes = new int[64];
  private static int image_predictor(int mode, int a, int b, int c) {
    int value = 0;
    if (mode == 1) {
      value = a;
    } else if (mode == 2) {
      value = b;
    } else if (mode == 3) {
      value = (a + b) / 2;
    } else if (mode == 4) {
      int guess = a + b - c;
      int da = guess - a;
      int db = guess - b;
      int dc = guess - c;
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
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int frame = 0;
    while (frame < 24) {
      int pixel = 0;
      while (pixel < 4096) {
        int x = pixel % 64;
        int y = pixel / 64;
        int pattern = (x * 31 + y * 43 + (x / 9) * (y / 7) * 71 + frame * 41) % 256;
        if ((x / 16 + y / 17 + frame) % 3 == 0) {
          pattern = (x * 13 + y * 7 + frame * 17) % 256;
        }
        original[pixel] = pattern;
        pixel = pixel + 1;
      }
      int row = 0;
      while (row < 64) {
        int mode = 0;
        int chosen = 0;
        int winning = 100000;
        while (mode < 5) {
          int col = 0;
          int cost = 0;
          while (col < 64) {
            pixel = row * 64 + col;
            int a = 0;
            int b = 0;
            int c = 0;
            if (col > 0) {
              a = original[pixel - 1];
            }
            if (row > 0) {
              b = original[pixel - 64];
              if (col > 0) {
                c = original[pixel - 65];
              }
            }
            int prediction = image_predictor(mode, a, b, c);
            int error_value = (original[pixel] - prediction + 256) % 256;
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
        int col = 0;
        while (col < 64) {
          pixel = row * 64 + col;
          int a = 0;
          int b = 0;
          int c = 0;
          if (col > 0) {
            a = original[pixel - 1];
          }
          if (row > 0) {
            b = original[pixel - 64];
            if (col > 0) {
              c = original[pixel - 65];
            }
          }
          int prediction = image_predictor(chosen, a, b, c);
          residuals[pixel] = (original[pixel] - prediction + 256) % 256;
          col = col + 1;
        }
        row = row + 1;
      }
      pixel = 0;
      while (pixel < 4096) {
        int a = 0;
        int b = 0;
        int c = 0;
        if (pixel % 64 > 0) {
          a = restored[pixel - 1];
        }
        if (pixel >= 64) {
          b = restored[pixel - 64];
          if (pixel % 64 > 0) {
            c = restored[pixel - 65];
          }
        }
        int mode = modes[pixel / 64];
        int prediction = image_predictor(mode, a, b, c);
        restored[pixel] = (residuals[pixel] + prediction) % 256;
        digest = mix(digest, restored[pixel]);
        pixel = pixel + 1;
      }
      frame = frame + 1;
    }
    return digest;
  }
}
