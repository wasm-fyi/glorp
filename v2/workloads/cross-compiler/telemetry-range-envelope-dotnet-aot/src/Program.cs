using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Maintains segment-tree minima and maxima for streaming sensor corrections and interval alarm queries.
    private static readonly int[] floor_tree = new int[4096];
    private static readonly int[] ceil_tree = new int[4096];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var station = 0;
      while (station < 28) {
        var pos = 0;
        while (pos < 2048) {
          var value = (pos * 113 + (pos / 31) * 73 + station * 19) % 2048;
          floor_tree[pos + 2048] = value;
          ceil_tree[pos + 2048] = value;
          pos = pos + 1;
        }
        pos = 2047;
        while (pos > 0) {
          var lo = floor_tree[2 * pos];
          var hi = ceil_tree[2 * pos];
          if (floor_tree[2 * pos + 1] < lo) {
            lo = floor_tree[2 * pos + 1];
          }
          if (ceil_tree[2 * pos + 1] > hi) {
            hi = ceil_tree[2 * pos + 1];
          }
          floor_tree[pos] = lo;
          ceil_tree[pos] = hi;
          pos = pos - 1;
        }
        var operation = 0;
        while (operation < 4096) {
          if (operation % 3 == 0) {
            pos = 2048 + (operation * 73 + station * 19) % 2048;
            var value_2 = (operation * 29 + station * 131 + (operation / 13) * 337) % 2048;
            floor_tree[pos] = value_2;
            ceil_tree[pos] = value_2;
            pos = pos / 2;
            while (pos > 0) {
              var lo_2 = floor_tree[2 * pos];
              var hi_2 = ceil_tree[2 * pos];
              if (floor_tree[2 * pos + 1] < lo_2) {
                lo_2 = floor_tree[2 * pos + 1];
              }
              if (ceil_tree[2 * pos + 1] > hi_2) {
                hi_2 = ceil_tree[2 * pos + 1];
              }
              floor_tree[pos] = lo_2;
              ceil_tree[pos] = hi_2;
              pos = pos / 2;
            }
          } else {
            var left = (operation * 79 + station * 89 + (operation / 17) * 189) % 1976;
            var right = left + 2 + (operation * 13 + station * 17) % 71;
            left = left + 2048;
            right = right + 2048;
            var low = 2048;
            var high = 0;
            while (left < right) {
              if (left % 2 == 1) {
                if (floor_tree[left] < low) {
                  low = floor_tree[left];
                }
                if (ceil_tree[left] > high) {
                  high = ceil_tree[left];
                }
                left = left + 1;
              }
              if (right % 2 == 1) {
                right = right - 1;
                if (floor_tree[right] < low) {
                  low = floor_tree[right];
                }
                if (ceil_tree[right] > high) {
                  high = ceil_tree[right];
                }
              }
              left = left / 2;
              right = right / 2;
            }
            digest = mix(digest, high);
            digest = mix(digest, low);
          }
          operation = operation + 1;
        }
        station = station + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
