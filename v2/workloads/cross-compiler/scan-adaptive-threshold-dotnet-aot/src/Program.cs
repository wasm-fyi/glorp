using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Binarizes unevenly illuminated document scans using integral sums, local variances and row run lengths.
    private static readonly int[] summed = new int[6305];
    private static readonly int[] squared = new int[6305];
    private static readonly int[] sampled = new int[6144];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var scan_id = 0;
      while (scan_id < 32) {
        var x = 0;
        while (x < 97) {
          summed[x] = 0;
          squared[x] = 0;
          x = x + 1;
        }
        var y = 0;
        while (y < 64) {
          var row_sum = 0;
          var row_square = 0;
          summed[(y + 1) * 97] = 0;
          squared[(y + 1) * 97] = 0;
          x = 0;
          while (x < 96) {
            var pixel = 126 + (x * 13 + 19 * (y / 11) + 7 * scan_id) % 113;
            if ((x + y * 7 + (scan_id / 2) * 13) % 31 < 8) {
              pixel = pixel / 3 + (x * y) % 19;
            }
            sampled[y * 96 + x] = pixel;
            row_sum = row_sum + pixel;
            row_square = row_square + pixel * pixel;
            summed[(y + 1) * 97 + x + 1] = row_sum + summed[y * 97 + x + 1];
            squared[(y + 1) * 97 + x + 1] = row_square + squared[y * 97 + x + 1];
            x = x + 1;
          }
          y = y + 1;
        }
        y = 0;
        while (y < 64) {
          x = 0;
          var run = 0;
          while (x < 96) {
            var left = 0;
            var right = 96;
            var top = 0;
            var bottom = 64;
            if (x >= 5) {
              left = x - 5;
            }
            if (x < 90) {
              right = x + 6;
            }
            if (y >= 4) {
              top = y - 4;
            }
            if (y < 59) {
              bottom = y + 5;
            }
            var area = (right - left) * (bottom - top);
            var ul = top * 97 + left;
            var ur = top * 97 + right;
            var ll = bottom * 97 + left;
            var lr = bottom * 97 + right;
            var local_sum = summed[lr] + summed[ul] - summed[ur] - summed[ll];
            var local_square = squared[lr] + squared[ul] - squared[ur] - squared[ll];
            var avg = local_sum / area;
            var spread = local_square / area - avg * avg;
            var cut = avg - 9;
            if (spread > 2600) {
              cut = avg - 18;
            }
            if (sampled[y * 96 + x] < cut) {
              run = run + 1;
            } else if (run > 0) {
              digest = mix(digest, (x - run) * 128 + run);
              run = 0;
            }
            x = x + 1;
          }
          if (run > 0) {
            digest = mix(digest, (96 - run) * 128 + run);
          }
          digest = mix(digest, 16384 + y);
          y = y + 1;
        }
        scan_id = scan_id + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
