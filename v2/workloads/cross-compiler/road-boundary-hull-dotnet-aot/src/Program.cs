using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Constructs convex parcel boundaries using an integer monotone-chain hull over bucket-sorted survey points.
    private static readonly int[] x_values = new int[768];
    private static readonly int[] y_values = new int[768];
    private static readonly int[] bucket_head = new int[1024];
    private static readonly int[] bucket_next = new int[769];
    private static readonly int[] hull_stack = new int[1536];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var parcel = 0;
      while (parcel < 26) {
        var x = 0;
        while (x < 1024) {
          bucket_head[x] = 0;
          x = x + 1;
        }
        var point = 1;
        while (point <= 768) {
          x = (point * 89 + parcel * 31) % 1024;
          bucket_next[point] = bucket_head[x];
          bucket_head[x] = point;
          point = point + 1;
        }
        x = 0;
        point = 0;
        while (x < 1024) {
          var candidate = bucket_head[x];
          if (candidate > 0) {
            x_values[point] = x;
            y_values[point] = (candidate * 83 + (candidate / 17) * 59 + parcel * 23) % 1024;
            point = point + 1;
          }
          x = x + 1;
        }
        var used = 0;
        var pass_id = 0;
        while (pass_id < 2) {
          var c = 0;
          var threshold = used;
          while (c < point) {
            var i = c;
            if (pass_id > 0) {
              i = point - c - 1;
            }
            var dropping = 1;
            while (used >= threshold + 2 && dropping > 0) {
              var a = hull_stack[used - 2];
              var b = hull_stack[used - 1];
              var turn = (x_values[b] - x_values[a]) * (y_values[i] - y_values[a]) - (y_values[b] - y_values[a]) * (x_values[i] - x_values[a]);
              if (turn <= 0) {
                used = used - 1;
              } else {
                dropping = 0;
              }
            }
            hull_stack[used] = i;
            used = used + 1;
            c = c + 1;
          }
          used = used - 1;
          pass_id = pass_id + 1;
        }
        var i_2 = 0;
        var area2 = 0;
        while (i_2 < used) {
          var current = hull_stack[i_2];
          var successor = hull_stack[(i_2 + 1) % used];
          area2 = area2 + x_values[current] * y_values[successor] - y_values[current] * x_values[successor];
          i_2 = i_2 + 1;
        }
        digest = mix(digest, used);
        digest = mix(digest, area2);
        parcel = parcel + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
