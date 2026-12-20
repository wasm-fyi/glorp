using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Selects a 16-color palette with weighted mixture splitting and remaps pixels by nearest color.
    private static readonly int[] pixels = new int[4096];
    private static readonly int[] weights = new int[512];
    private static readonly int[] group_lo = new int[16];
    private static readonly int[] group_hi = new int[16];
    private static readonly int[] palette = new int[16];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var frame = 0;
      while (frame < 28) {
        var index = 0;
        while (index < 512) {
          weights[index] = 0;
          index = index + 1;
        }
        index = 0;
        while (index < 4096) {
          var x = index % 64;
          var y = index / 64;
          var r = (x / 9 + y / 15 + frame * 31 + index % 5) % 8;
          var g = (y / 6 + x / 11 + frame * 17 + index % 7) % 8;
          var b = (x / 11 + y / 13 + frame * 13 + index % 3) % 8;
          var packed = r * 64 + g * 8 + b;
          pixels[index] = packed;
          weights[packed] = weights[packed] + 1;
          index = index + 1;
        }
        group_lo[0] = 0;
        group_hi[0] = 511;
        var groups = 1;
        while (groups < 16) {
          var selected = 0;
          var best = 0;
          var group_id = 0;
          while (group_id < groups) {
            var lo = group_lo[group_id];
            var hi = group_hi[group_id];
            var count = 0;
            var color = lo;
            while (color <= hi) {
              count = count + weights[color];
              color = color + 1;
            }
            var cost = count * (hi - lo);
            if (cost > best) {
              best = cost;
              selected = group_id;
            }
            group_id = group_id + 1;
          }
          var lo_2 = group_lo[selected];
          var hi_2 = group_hi[selected];
          var count_2 = 0;
          var color_2 = lo_2;
          while (color_2 <= hi_2) {
            count_2 = count_2 + weights[color_2];
            color_2 = color_2 + 1;
          }
          color_2 = lo_2;
          var left_count = weights[color_2];
          while (2 * left_count < count_2 && color_2 < hi_2 - 1) {
            color_2 = color_2 + 1;
            left_count = left_count + weights[color_2];
          }
          group_hi[selected] = color_2;
          group_lo[groups] = color_2 + 1;
          group_hi[groups] = hi_2;
          groups = groups + 1;
        }
        var group_id_2 = 0;
        while (group_id_2 < groups) {
          var color_3 = group_lo[group_id_2];
          var count_3 = 0;
          var sr = 0;
          var sg = 0;
          var sb = 0;
          while (color_3 <= group_hi[group_id_2]) {
            var weight = weights[color_3];
            count_3 = count_3 + weight;
            sr = sr + weight * (color_3 / 64);
            sg = sg + weight * ((color_3 / 8) % 8);
            sb = sb + weight * (color_3 % 8);
            color_3 = color_3 + 1;
          }
          palette[group_id_2] = 0;
          if (count_3 > 0) {
            palette[group_id_2] = (sr / count_3) * 64 + (sg / count_3) * 8 + sb / count_3;
          }
          digest = mix(digest, palette[group_id_2]);
          group_id_2 = group_id_2 + 1;
        }
        index = 0;
        while (index < 4096) {
          var color_4 = pixels[index];
          var r_2 = color_4 / 64;
          var g_2 = (color_4 / 8) % 8;
          var b_2 = color_4 % 8;
          var distance = 1000;
          var nearest = 0;
          group_id_2 = 0;
          while (group_id_2 < groups) {
            color_4 = palette[group_id_2];
            var dr = r_2 - color_4 / 64;
            var dg = g_2 - (color_4 / 8) % 8;
            var db = b_2 - color_4 % 8;
            var error_value = dr * dr * 2 + dg * dg * 3 + db * db;
            if (error_value < distance) {
              distance = error_value;
              nearest = group_id_2;
            }
            group_id_2 = group_id_2 + 1;
          }
          digest = mix(digest, nearest);
          index = index + 1;
        }
        frame = frame + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
