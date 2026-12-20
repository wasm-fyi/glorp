using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Smooths per-depot dispatch demand under volume windows, short retry queues and hysteretic staffing limits.
    private static readonly int[] accepted = new int[64];
    private static readonly int[] waits = new int[64];
    private static readonly int[] active_staff = new int[64];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var cycle = 0;
      while (cycle < 33) {
        var depot = 0;
        while (depot < 64) {
          accepted[depot] = 0;
          waits[depot] = 0;
          active_staff[depot] = 0;
          depot = depot + 1;
        }
        var minute = 0;
        while (minute < 360) {
          depot = 0;
          while (depot < 64) {
            var inbound = (31 * depot + 29 * minute + (minute / 17) * cycle) % 91;
            var waiting = waits[depot] + inbound;
            if (waiting > 81 && active_staff[depot] < 6) {
              active_staff[depot] = active_staff[depot] + 1;
            } else if (waiting < 29 && active_staff[depot] > 0) {
              active_staff[depot] = active_staff[depot] - 1;
            }
            var shipped = 14 + active_staff[depot] * 6 + depot % 11;
            if (shipped > waiting) {
              shipped = waiting;
            }
            waits[depot] = waiting - shipped;
            if (waits[depot] > 137) {
              waits[depot] = 137;
            }
            accepted[depot] = accepted[depot] + shipped;
            depot = depot + 1;
          }
          minute = minute + 1;
        }
        depot = 0;
        while (depot < 64) {
          digest = mix(digest, accepted[depot] + 91 * waits[depot] + active_staff[depot]);
          depot = depot + 1;
        }
        cycle = cycle + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
