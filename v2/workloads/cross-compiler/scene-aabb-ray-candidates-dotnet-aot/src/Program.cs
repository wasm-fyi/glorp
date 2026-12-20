using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Builds a static bounding-volume tree and enumerates candidate occluders for fixed-point visibility rays.
    private static readonly int[] min_x = new int[512];
    private static readonly int[] max_x = new int[512];
    private static readonly int[] min_y = new int[512];
    private static readonly int[] max_y = new int[512];
    private static readonly int[] pending = new int[512];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var scene = 0;
      while (scene < 26) {
        var item = 0;
        while (item < 256) {
          var sector_x = (item / 16) % 4;
          var sector_y = (item / 64) % 4;
          var x = sector_x * 128 + (item * 97 + scene * 71) % 113;
          var y = sector_y * 128 + (item * 71 + scene * 97) % 113;
          min_x[256 + item] = x;
          min_y[256 + item] = y;
          max_x[256 + item] = x + 4 + (item * 43 + scene * 17) % 29;
          max_y[256 + item] = y + 4 + (item * 37 + scene * 23) % 25;
          item = item + 1;
        }
        var node_id = 255;
        while (node_id > 0) {
          var left = 2 * node_id;
          var right = left + 1;
          min_x[node_id] = min_x[left];
          min_y[node_id] = min_y[left];
          max_x[node_id] = max_x[left];
          max_y[node_id] = max_y[left];
          if (min_x[right] < min_x[node_id]) {
            min_x[node_id] = min_x[right];
          }
          if (min_y[right] < min_y[node_id]) {
            min_y[node_id] = min_y[right];
          }
          if (max_x[right] > max_x[node_id]) {
            max_x[node_id] = max_x[right];
          }
          if (max_y[right] > max_y[node_id]) {
            max_y[node_id] = max_y[right];
          }
          node_id = node_id - 1;
        }
        var ray_id = 0;
        while (ray_id < 320) {
          var x_2 = (ray_id * 29 + scene * 47) % 99;
          var y_2 = (ray_id * 31 + scene * 67 + (ray_id / 17) * 13) % 512;
          var slope = (ray_id * 53 + scene * 23) % 145 - 72;
          var hits = 0;
          var hit_ids = 0;
          pending[0] = 1;
          var depth = 1;
          while (depth > 0) {
            depth = depth - 1;
            node_id = pending[depth];
            var start_x = min_x[node_id];
            var stop_x = max_x[node_id];
            if (x_2 > start_x) {
              start_x = x_2;
            }
            if (start_x <= stop_x) {
              var at_start = 64 * y_2 + slope * (start_x - x_2);
              var at_stop = 64 * y_2 + slope * (stop_x - x_2);
              var bottom = at_start;
              var top = at_stop;
              if (at_start > at_stop) {
                bottom = at_stop;
                top = at_start;
              }
              if (top >= 64 * min_y[node_id] && bottom <= 64 * max_y[node_id]) {
                if (node_id >= 256) {
                  hits = hits + 1;
                  hit_ids = hit_ids + node_id - 255;
                } else {
                  pending[depth] = 2 * node_id + 1;
                  pending[depth + 1] = 2 * node_id;
                  depth = depth + 2;
                }
              }
            }
          }
          digest = mix(digest, hits);
          digest = mix(digest, hit_ids);
          ray_id = ray_id + 1;
        }
        scene = scene + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
