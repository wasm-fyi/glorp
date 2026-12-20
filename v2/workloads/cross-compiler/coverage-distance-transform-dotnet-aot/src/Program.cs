using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes.
    private static readonly int[] base_map = new int[3072];
    private static readonly int[] horizontal = new int[3072];
    private static readonly int[] result_map = new int[3072];
    private static readonly int[] ridge = new int[64];
    private static readonly int[] boundary = new int[64];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var district = 0;
      while (district < 22) {
        var x = 0;
        while (x < 3072) {
          base_map[x] = 16384;
          if ((x * 97 + (x / 29) * 43 + 17 * district) % 199 < 4) {
            base_map[x] = 0;
          }
          x = x + 1;
        }
        var axis = 0;
        while (axis < 2) {
          var lines = 48;
          var span = 64;
          var stride = 1;
          if (axis == 1) {
            lines = 64;
            span = 48;
            stride = 64;
          }
          var line_id = 0;
          while (line_id < lines) {
            var origin = line_id * 64;
            if (axis == 1) {
              origin = line_id;
            }
            var size = 1;
            ridge[0] = 0;
            boundary[0] = -16384;
            var pos = 1;
            while (pos < span) {
              var p = origin + pos * stride;
              var current = base_map[p];
              if (axis == 1) {
                current = horizontal[p];
              }
              var start_at = 0;
              var searching = 1;
              while (searching > 0) {
                var prior = ridge[size - 1];
                var q = origin + prior * stride;
                var previous = base_map[q];
                if (axis == 1) {
                  previous = horizontal[q];
                }
                var numerator = current + pos * pos - previous - prior * prior;
                var denominator = 2 * (pos - prior);
                start_at = numerator / denominator;
                if (numerator > 0 && numerator % denominator > 0) {
                  start_at = start_at + 1;
                }
                if (start_at > boundary[size - 1]) {
                  searching = 0;
                } else {
                  size = size - 1;
                }
              }
              ridge[size] = pos;
              boundary[size] = start_at;
              size = size + 1;
              pos = pos + 1;
            }
            var v = 0;
            pos = 0;
            while (pos < span) {
              var next_id = v + 1;
              var choosing = 1;
              while (next_id < size && choosing > 0) {
                if (boundary[next_id] <= pos) {
                  v = next_id;
                  next_id = next_id + 1;
                } else {
                  choosing = 0;
                }
              }
              var source_id = ridge[v];
              var delta = pos - source_id;
              var q_2 = origin + source_id * stride;
              var p_2 = origin + pos * stride;
              if (axis == 0) {
                horizontal[p_2] = base_map[q_2] + delta * delta;
              } else {
                result_map[p_2] = horizontal[q_2] + delta * delta;
              }
              pos = pos + 1;
            }
            line_id = line_id + 1;
          }
          axis = axis + 1;
        }
        x = 0;
        while (x < 3072) {
          digest = mix(digest, result_map[x]);
          x = x + 1;
        }
        district = district + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
