using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Builds warehouse picking tours using nearest-neighbor seeding and bounded first-improvement two-opt.
    private static readonly int[] coordinates_x = new int[88];
    private static readonly int[] coordinates_y = new int[88];
    private static readonly int[] distance_map = new int[7744];
    private static readonly int[] order_ids = new int[88];
    private static readonly int[] picked = new int[88];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var wave = 0;
      while (wave < 18) {
        var item = 0;
        while (item < 88) {
          coordinates_x[item] = (item * 31 + (item / 9) * 71 + wave * 17) % 171;
          coordinates_y[item] = (item * 19 + (item / 11) * 97 + wave * 31) % 147;
          picked[item] = 0;
          item = item + 1;
        }
        item = 0;
        while (item < 88) {
          var other = 0;
          while (other < 88) {
            var dx = coordinates_x[item] - coordinates_x[other];
            var dy = coordinates_y[item] - coordinates_y[other];
            if (dx < 0) {
              dx = 0 - dx;
            }
            if (dy < 0) {
              dy = 0 - dy;
            }
            distance_map[item * 88 + other] = dx + dy;
            other = other + 1;
          }
          item = item + 1;
        }
        var current = 0;
        order_ids[0] = current;
        picked[current] = 1;
        var pos = 1;
        while (pos < 88) {
          var selected = 0;
          var best = 1000;
          item = 0;
          while (item < 88) {
            var distance = distance_map[current * 88 + item];
            if (picked[item] == 0 && distance < best) {
              selected = item;
              best = distance;
            }
            item = item + 1;
          }
          order_ids[pos] = selected;
          picked[selected] = 1;
          current = selected;
          pos = pos + 1;
        }
        var iteration = 0;
        var improving = 1;
        while (iteration < 64 && improving > 0) {
          improving = 0;
          var left = 0;
          while (left < 86 && improving == 0) {
            var a = order_ids[left];
            var b = order_ids[left + 1];
            var right = left + 2;
            while (right < 88 && improving == 0) {
              var c = order_ids[right];
              var d = order_ids[(right + 1) % 88];
              var old_cost = distance_map[a * 88 + b] + distance_map[c * 88 + d];
              var new_cost = distance_map[a * 88 + c] + distance_map[b * 88 + d];
              if (new_cost < old_cost) {
                var lo = left + 1;
                var hi = right;
                while (lo < hi) {
                  var swap = order_ids[lo];
                  order_ids[lo] = order_ids[hi];
                  order_ids[hi] = swap;
                  lo = lo + 1;
                  hi = hi - 1;
                }
                improving = 1;
              }
              right = right + 1;
            }
            left = left + 1;
          }
          iteration = iteration + 1;
        }
        pos = 0;
        var total = 0;
        while (pos < 88) {
          var a_2 = order_ids[pos];
          var b_2 = order_ids[(pos + 1) % 88];
          total = total + distance_map[a_2 * 88 + b_2];
          digest = mix(digest, a_2);
          pos = pos + 1;
        }
        digest = mix(digest, total);
        wave = wave + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
