using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Searches displaced block candidates with a sum-of-absolute-differences cost and motion tie-breaking.
    private static readonly int[] first_frame = new int[3072];
    private static readonly int[] second_frame = new int[3072];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var pair_id = 0;
      while (pair_id < 18) {
        var sample = 0;
        while (sample < 3072) {
          var y = sample / 64;
          var x = sample % 64;
          first_frame[sample] = (x * 97 + y * 131 + (x / 9) * (y / 7) * 43 + pair_id * 19) % 256;
          sample = sample + 1;
        }
        sample = 0;
        while (sample < 3072) {
          var y_2 = sample / 64;
          var x_2 = sample % 64;
          var sx = (x_2 + 64 + (x_2 / 21) * 2 - pair_id % 5 - 1) % 64;
          var sy = (y_2 + 48 + (y_2 / 17) * 3 - pair_id % 7 - 1) % 48;
          second_frame[sample] = (first_frame[sy * 64 + sx] + (sample * 17 + pair_id * 19) % 7) % 256;
          sample = sample + 1;
        }
        var y_3 = 4;
        while (y_3 < 36) {
          var x_3 = 4;
          while (x_3 < 52) {
            var vertical = 0;
            var winner = 100000;
            var mv = 0;
            while (vertical < 9) {
              var horizontal = 0;
              while (horizontal < 9) {
                var fx = x_3 + horizontal - 4;
                var fy = y_3 + vertical - 4;
                var error_value = 0;
                var j = 0;
                while (j < 8) {
                  var i = 0;
                  while (i < 8) {
                    var diff = first_frame[(fy + j) * 64 + fx + i] - second_frame[(y_3 + j) * 64 + x_3 + i];
                    if (diff < 0) {
                      diff = 0 - diff;
                    }
                    error_value = error_value + diff;
                    i = i + 1;
                  }
                  j = j + 1;
                }
                var dx = horizontal - 4;
                var dy = vertical - 4;
                error_value = error_value * 17 + dx * dx + dy * dy;
                if (error_value < winner) {
                  winner = error_value;
                  mv = 9 * vertical + horizontal;
                }
                horizontal = horizontal + 1;
              }
              vertical = vertical + 1;
            }
            digest = mix(digest, mv);
            digest = mix(digest, winner);
            x_3 = x_3 + 8;
          }
          y_3 = y_3 + 8;
        }
        pair_id = pair_id + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
