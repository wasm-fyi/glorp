using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Classifies sampled equipment alarms with filtered readings, asymmetric thresholds and persistence timers.
    private static readonly int[] calibration = new int[64];
    private static readonly int[] filtered = new int[64];
    private static readonly int[] state_at = new int[64];
    private static readonly int[] persistence = new int[64];
    private static readonly int[] faults = new int[64];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var installation = 0;
      while (installation < 28) {
        var station = 0;
        while (station < 64) {
          calibration[station] = 100 + (station * 97 + installation * 71) % 281;
          filtered[station] = calibration[station];
          state_at[station] = 0;
          persistence[station] = 0;
          faults[station] = 0;
          station = station + 1;
        }
        var t = 0;
        while (t < 768) {
          station = 0;
          while (station < 64) {
            var phase = (t * 17 + station * 31 + installation * 71) % 157;
            var signal = calibration[station] + (t * 71 + (t / 27) * 19 + station * 31) % 67 - 31;
            if (phase > 91) {
              signal = signal + 81 + (phase * 13 + station * 17) % 61;
            }
            if ((station * 47 + installation * 37 + t * 31) % 87 < 3) {
              faults[station] = faults[station] + 1;
            } else {
              var smoothed = (filtered[station] * 3 + signal) / 4;
              filtered[station] = smoothed;
              var state = state_at[station];
              var goal_state = state;
              var center = calibration[station];
              if (state == 0 && smoothed >= center + 62) {
                goal_state = 1;
              } else if (state == 1 && smoothed >= center + 94) {
                goal_state = 2;
              } else if (state == 2 && smoothed < center + 75) {
                goal_state = 1;
              } else if (state == 1 && smoothed < center + 45) {
                goal_state = 0;
              }
              if (state != goal_state) {
                var timer = persistence[station] + 1;
                persistence[station] = timer;
                if (timer >= 2 + (station % 5)) {
                  state_at[station] = goal_state;
                  persistence[station] = 0;
                  digest = mix(digest, 192 * t + 3 * station + goal_state);
                }
              } else {
                persistence[station] = 0;
              }
            }
            station = station + 1;
          }
          t = t + 1;
        }
        station = 0;
        while (station < 64) {
          digest = mix(digest, faults[station]);
          digest = mix(digest, filtered[station]);
          station = station + 1;
        }
        installation = installation + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
