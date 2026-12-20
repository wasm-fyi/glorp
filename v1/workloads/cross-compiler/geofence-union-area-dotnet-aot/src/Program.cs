using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Sweeps geofence rectangles to compute union area and boundary length over a raster coordinate domain.
    private static readonly int[] change_head = new int[257];
    private static readonly int[] event_next = new int[1025];
    private static readonly int[] event_lower = new int[1025];
    private static readonly int[] event_upper = new int[1025];
    private static readonly int[] coverage_units = new int[192];
    private static readonly int[] previous_mask = new int[192];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var zone = 0;
      while (zone < 30) {
        var x = 0;
        while (x <= 256) {
          change_head[x] = 0;
          x = x + 1;
        }
        var y = 0;
        while (y < 192) {
          coverage_units[y] = 0;
          previous_mask[y] = 0;
          y = y + 1;
        }
        var item = 0;
        while (item < 512) {
          var left = (item * 73 + (item / 17) * 47 + zone * 37) % 256;
          var lower = (item * 31 + (item / 19) * 13 + zone * 71) % 192;
          var right = left + 1 + (item * 19 + zone * 17) % 27;
          var upper = lower + 1 + (item * 83 + zone * 41) % 19;
          if (right > 256) {
            right = 256;
          }
          if (upper > 192) {
            upper = 192;
          }
          var opening = item * 2 + 1;
          var closing = opening + 1;
          event_next[opening] = change_head[left];
          event_lower[opening] = lower;
          event_upper[opening] = upper;
          change_head[left] = opening;
          event_next[closing] = change_head[right];
          event_lower[closing] = lower;
          event_upper[closing] = upper;
          change_head[right] = closing;
          item = item + 1;
        }
        var area = 0;
        var perimeter = 0;
        x = 0;
        while (x <= 256) {
          var event_id = change_head[x];
          while (event_id > 0) {
            y = event_lower[event_id];
            var upper_2 = event_upper[event_id];
            var direction = 1;
            if (event_id % 2 == 0) {
              direction = -1;
            }
            while (y < upper_2) {
              coverage_units[y] = coverage_units[y] + direction;
              y = y + 1;
            }
            event_id = event_next[event_id];
          }
          y = 0;
          var below = 0;
          while (y < 192) {
            var state = 0;
            if (coverage_units[y] > 0) {
              state = 1;
            }
            if (state != below) {
              perimeter = perimeter + 1;
            }
            if (state != previous_mask[y]) {
              perimeter = perimeter + 1;
            }
            previous_mask[y] = state;
            below = state;
            area = area + state;
            y = y + 1;
          }
          perimeter = perimeter + below;
          x = x + 1;
        }
        digest = mix(digest, area);
        digest = mix(digest, perimeter);
        zone = zone + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
