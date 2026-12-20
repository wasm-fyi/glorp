using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Estimates camera translation from sparse feature correspondences with bounded-consensus scoring and a robust refinement.
    private static readonly int[] delta_x = new int[288];
    private static readonly int[] delta_y = new int[288];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var frame = 0;
      while (frame < 34) {
        var original_x = (frame * 17 + 41) % 73 - 36;
        var original_y = (frame * 19 + 71) % 85 - 42;
        var i = 0;
        while (i < 288) {
          var nx = (i * 37 + frame * 31 + (i / 17) * 19) % 11 - 5;
          var ny = (i * 47 + frame * 43 + (i / 19) * 31) % 13 - 6;
          if ((i * 71 + frame * 13) % 97 < 27) {
            nx = (i * 71 + frame * 13) % 119 - 59;
            ny = (i * 37 + frame * 73) % 139 - 69;
          }
          delta_x[i] = original_x + nx;
          delta_y[i] = original_y + ny;
          i = i + 1;
        }
        var trial = 0;
        var inlier_best = 0;
        var cost_best = 10000000;
        var pick_x = 0;
        var pick_y = 0;
        while (trial < 80) {
          var candidate = (trial * 71 + frame * 31) % 288;
          var x = delta_x[candidate];
          var y = delta_y[candidate];
          var count = 0;
          var cost = 0;
          i = 0;
          while (i < 288) {
            var dx = delta_x[i] - x;
            var dy = delta_y[i] - y;
            var error_value = dx * dx + dy * dy;
            if (error_value <= 113) {
              count = count + 1;
              cost = cost + error_value;
            }
            i = i + 1;
          }
          if (count > inlier_best || (count == inlier_best && cost < cost_best)) {
            inlier_best = count;
            cost_best = cost;
            pick_x = x;
            pick_y = y;
          }
          trial = trial + 1;
        }
        var sum_x = 0;
        var sum_y = 0;
        i = 0;
        while (i < 288) {
          var x_2 = delta_x[i];
          var y_2 = delta_y[i];
          var dx_2 = x_2 - pick_x;
          var dy_2 = y_2 - pick_y;
          if (dx_2 * dx_2 + dy_2 * dy_2 <= 113) {
            sum_x = sum_x + x_2;
            sum_y = sum_y + y_2;
          }
          i = i + 1;
        }
        var center_x = sum_x / inlier_best;
        var center_y = sum_y / inlier_best;
        digest = mix(digest, center_x + 1024);
        digest = mix(digest, center_y + 1024);
        digest = mix(digest, inlier_best);
        digest = mix(digest, cost_best);
        frame = frame + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
