using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Uses a Fenwick histogram to track stock price percentiles during alternating batched restocks and markdowns.
    private static readonly int[] bin_counts = new int[1025];
    private static readonly int[] inventory = new int[3072];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var region = 0;
      while (region < 14) {
        var pos = 0;
        while (pos < 1025) {
          bin_counts[pos] = 0;
          pos = pos + 1;
        }
        var item = 0;
        while (item < 3072) {
          var price = 1 + (item * 23 + (item / 11) * 69 + region * 7) % 1024;
          inventory[item] = price;
          pos = price;
          while (pos <= 1024) {
            bin_counts[pos] = bin_counts[pos] + 1;
            var step = 1;
            while ((pos / step) % 2 == 0) {
              step = step * 2;
            }
            pos = pos + step;
          }
          item = item + 1;
        }
        var order = 0;
        while (order < 3072) {
          item = (order * 19 + region * 7) % 3072;
          var old_price = inventory[item];
          var new_price = 1 + (old_price * 5 + (order % 17) * 39 + region) % 1024;
          inventory[item] = new_price;
          pos = old_price;
          while (pos <= 1024) {
            bin_counts[pos] = bin_counts[pos] - 1;
            var step_2 = 1;
            while ((pos / step_2) % 2 == 0) {
              step_2 = step_2 * 2;
            }
            pos = pos + step_2;
          }
          pos = new_price;
          while (pos <= 1024) {
            bin_counts[pos] = bin_counts[pos] + 1;
            var step_3 = 1;
            while ((pos / step_3) % 2 == 0) {
              step_3 = step_3 * 2;
            }
            pos = pos + step_3;
          }
          if (order % 13 == 0) {
            var target = 1 + (order * 179 + region * 7) % 3072;
            var jump = 1024;
            pos = 0;
            while (jump > 0) {
              var candidate = pos + jump;
              if (candidate <= 1024) {
                if (bin_counts[candidate] < target) {
                  target = target - bin_counts[candidate];
                  pos = candidate;
                }
              }
              jump = jump / 2;
            }
            digest = mix(digest, pos + 1);
          }
          order = order + 1;
        }
        region = region + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
