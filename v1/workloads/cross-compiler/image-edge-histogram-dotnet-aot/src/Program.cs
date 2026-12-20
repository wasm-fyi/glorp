using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Sobel gradients, non-maximum suppression and orientation histograms.
    private static readonly int[] pixels = new int[12288];
    private static readonly int[] gradient = new int[12288];
    private static readonly int[] orientation = new int[12288];
    private static readonly int[] histogram = new int[192];
    private static int absolute(int x) {
      if (x < 0) {
        return -x;
      }
      return x;
    }
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var frame = 0;
      while (frame < 14) {
        var i = 0;
        while (i < 12288) {
          var x = i % 128;
          var y = i / 128;
          pixels[i] = (x * x + y * 9 + frame * 21 + (x / 23) * (y / 14) * 71) % 256;
          gradient[i] = 0;
          i = i + 1;
        }
        i = 0;
        while (i < 192) {
          histogram[i] = 0;
          i = i + 1;
        }
        var y_2 = 1;
        while (y_2 < 95) {
          var x_2 = 1;
          while (x_2 < 127) {
            var p = y_2 * 128 + x_2;
            var a = pixels[p - 129];
            var b = pixels[p - 128];
            var c = pixels[p - 127];
            var d = pixels[p - 1];
            var f = pixels[p + 1];
            var g = pixels[p + 127];
            var h = pixels[p + 128];
            var j = pixels[p + 129];
            var gx = c + 2 * f + j - a - 2 * d - g;
            var gy = g + 2 * h + j - a - 2 * b - c;
            var ax = absolute(gx);
            var ay = absolute(gy);
            var dir = 0;
            if (ay * 2 < ax) {
              dir = 0;
            } else if (ax * 2 < ay) {
              dir = 1;
            } else if (gx * gy >= 0) {
              dir = 2;
            } else {
              dir = 3;
            }
            orientation[p] = dir;
            gradient[p] = ax + ay;
            x_2 = x_2 + 1;
          }
          y_2 = y_2 + 1;
        }
        y_2 = 1;
        while (y_2 < 95) {
          var x_3 = 1;
          while (x_3 < 127) {
            var p_2 = y_2 * 128 + x_3;
            var dir_2 = orientation[p_2];
            var offset = 1;
            if (dir_2 == 1) {
              offset = 128;
            } else if (dir_2 == 2) {
              offset = 129;
            } else if (dir_2 == 3) {
              offset = 127;
            }
            var weight = gradient[p_2];
            if (weight > gradient[p_2 - offset] && weight >= gradient[p_2 + offset]) {
              var bin = ((y_2 / 16) * 8 + x_3 / 16) * 4 + dir_2;
              histogram[bin] = histogram[bin] + weight;
            }
            x_3 = x_3 + 1;
          }
          y_2 = y_2 + 1;
        }
        i = 0;
        while (i < 192) {
          digest = mix(digest, histogram[i]);
          i = i + 1;
        }
        frame = frame + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
