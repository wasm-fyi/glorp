using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Computes directional terrain shadows and direct solar exposure from integer horizon envelopes.
    private static readonly int[] ground = new int[3072];
    private static readonly int[] exposed = new int[3072];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var latitude = 0;
      while (latitude < 24) {
        var pos = 0;
        while (pos < 3072) {
          var x = pos % 64;
          var y = pos / 64;
          ground[pos] = 45 + ((x / 5) * (y / 7) * 19 + latitude * 53) % 173 + (x * 31 + y * 13 + latitude * 37) % 57;
          exposed[pos] = 0;
          pos = pos + 1;
        }
        var direction = 0;
        while (direction < 4) {
          var slope = 3 + (direction * 13 + latitude * 19) % 27;
          var lines = 48;
          var steps = 64;
          if (direction > 1) {
            lines = 64;
            steps = 48;
          }
          var line_id = 0;
          while (line_id < lines) {
            var step_id = 0;
            var skyline = 0;
            while (step_id < steps) {
              pos = line_id * 64 + step_id;
              if (direction == 1) {
                pos = line_id * 64 + 63 - step_id;
              } else if (direction == 2) {
                pos = 64 * step_id + line_id;
              } else if (direction == 3) {
                pos = 64 * (47 - step_id) + line_id;
              }
              var projection = ground[pos] * 16 + slope * step_id;
              if (projection >= skyline) {
                exposed[pos] = exposed[pos] + 20 + slope;
                skyline = projection;
              }
              step_id = step_id + 1;
            }
            line_id = line_id + 1;
          }
          direction = direction + 1;
        }
        pos = 0;
        while (pos < 3072) {
          digest = mix(digest, exposed[pos]);
          pos = pos + 1;
        }
        latitude = latitude + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
