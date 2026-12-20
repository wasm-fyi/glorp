using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Tracks planar waypoints with a three-link arm using discrete coordinate descent and joint-motion costs.
    private static int arm_sine(int angle) {
      var q = (angle + 72) % 24;
      var sign = 1;
      if (q >= 12) {
        q = q - 12;
        sign = -1;
      }
      if (q > 6) {
        q = 12 - q;
      }
      var y = 0;
      if (q == 1) {
        y = 265;
      } else if (q == 2) {
        y = 512;
      } else if (q == 3) {
        y = 724;
      } else if (q == 4) {
        y = 887;
      } else if (q == 5) {
        y = 989;
      } else if (q == 6) {
        y = 1024;
      }
      return sign * y;
    }
    private static int arm_error(int first, int second, int last, int x, int y) {
      var a1 = first;
      var a2 = first + second;
      var a3 = first + second + last;
      var dx = (arm_sine(a1 + 6) * 83 + arm_sine(a2 + 6) * 61 + arm_sine(a3 + 6) * 43) / 1024 - x;
      var dy = (arm_sine(a1) * 83 + arm_sine(a2) * 61 + arm_sine(a3) * 43) / 1024 - y;
      return dx * dx + dy * dy;
    }
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var cell = 0;
      while (cell < 34) {
        var a = 0;
        var b = 0;
        var c = 0;
        var waypoint = 0;
        while (waypoint < 160) {
          var x = (waypoint * 71 + (waypoint / 17) * 19 + cell * 83) % 273 - 136;
          var y_2 = (waypoint * 119 + (waypoint / 11) * 31 + cell * 53) % 273 - 136;
          var error_value = arm_error(a, b, c, x, y_2);
          var trial = 0;
          while (trial < 9) {
            var candidate = 0;
            var winner = 0;
            var best = error_value;
            while (candidate < 6) {
              var direction = 1;
              if (candidate % 2 == 0) {
                direction = -1;
              }
              var aa = a;
              var bb = b;
              var cc = c;
              if (candidate < 2) {
                aa = a + direction;
              } else if (candidate < 4) {
                bb = b + direction;
              } else {
                cc = c + direction;
              }
              var score = arm_error(aa, bb, cc, x, y_2) + 1;
              if (score < best) {
                best = score;
                winner = candidate + 1;
              }
              candidate = candidate + 1;
            }
            if (winner > 0) {
              var adjustment = 1;
              if (winner % 2 == 1) {
                adjustment = -1;
              }
              if (winner <= 2) {
                a = (a + 24 + adjustment) % 24;
              } else if (winner <= 4) {
                b = (b + 24 + adjustment) % 24;
              } else {
                c = (c + 24 + adjustment) % 24;
              }
              error_value = best - 1;
            } else {
              trial = 9;
            }
            trial = trial + 1;
          }
          digest = mix(digest, a * 576 + b * 24 + c);
          digest = mix(digest, error_value);
          waypoint = waypoint + 1;
        }
        cell = cell + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
