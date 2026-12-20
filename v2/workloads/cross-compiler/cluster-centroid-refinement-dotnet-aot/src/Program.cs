using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Refines three-dimensional point clusters with fixed-point Lloyd iterations and stable empty-cluster handling.
    private static readonly int[] coordinates_x = new int[1024];
    private static readonly int[] coordinates_y = new int[1024];
    private static readonly int[] coordinates_z = new int[1024];
    private static readonly int[] centroid_x = new int[12];
    private static readonly int[] centroid_y = new int[12];
    private static readonly int[] centroid_z = new int[12];
    private static readonly int[] accum_x = new int[12];
    private static readonly int[] accum_y = new int[12];
    private static readonly int[] accum_z = new int[12];
    private static readonly int[] cluster_count = new int[12];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var survey = 0;
      while (survey < 22) {
        var point = 0;
        while (point < 1024) {
          var motif = (point * 113 + survey * 17) % 12;
          coordinates_x[point] = motif * 31 + (point * 97 + (point / 17) * 71 + survey * 13) % 97;
          coordinates_y[point] = motif * 23 + (point * 113 + (point / 13) * 31 + survey * 37) % 113;
          coordinates_z[point] = (motif * 29 + (point / 31) * 17) % 200 + (point * 29 + survey * 31) % 107;
          point = point + 1;
        }
        var cluster = 0;
        while (cluster < 12) {
          point = (cluster * 59 + survey * 11) % 1024;
          centroid_x[cluster] = coordinates_x[point];
          centroid_y[cluster] = coordinates_y[point];
          centroid_z[cluster] = coordinates_z[point];
          cluster = cluster + 1;
        }
        var iteration = 0;
        while (iteration < 14) {
          cluster = 0;
          while (cluster < 12) {
            accum_x[cluster] = 0;
            accum_y[cluster] = 0;
            accum_z[cluster] = 0;
            cluster_count[cluster] = 0;
            cluster = cluster + 1;
          }
          var residual = 0;
          point = 0;
          while (point < 1024) {
            var x = coordinates_x[point];
            var y = coordinates_y[point];
            var z = coordinates_z[point];
            var best = 1000000;
            var winner = 0;
            cluster = 0;
            while (cluster < 12) {
              var dx = x - centroid_x[cluster];
              var dy = y - centroid_y[cluster];
              var dz = z - centroid_z[cluster];
              var distance = dx * dx + dy * dy + dz * dz;
              if (distance < best) {
                best = distance;
                winner = cluster;
              }
              cluster = cluster + 1;
            }
            accum_x[winner] = accum_x[winner] + x;
            accum_y[winner] = accum_y[winner] + y;
            accum_z[winner] = accum_z[winner] + z;
            cluster_count[winner] = cluster_count[winner] + 1;
            residual = residual + best;
            point = point + 1;
          }
          cluster = 0;
          while (cluster < 12) {
            var count = cluster_count[cluster];
            if (count > 0) {
              var x_sum = accum_x[cluster];
              var y_sum = accum_y[cluster];
              var z_sum = accum_z[cluster];
              centroid_x[cluster] = x_sum / count;
              centroid_y[cluster] = y_sum / count;
              centroid_z[cluster] = z_sum / count;
            }
            cluster = cluster + 1;
          }
          digest = mix(digest, residual);
          iteration = iteration + 1;
        }
        cluster = 0;
        while (cluster < 12) {
          digest = mix(digest, centroid_x[cluster] * 11 + centroid_y[cluster] * 17 + centroid_z[cluster] * 23);
          digest = mix(digest, cluster_count[cluster]);
          cluster = cluster + 1;
        }
        survey = survey + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
