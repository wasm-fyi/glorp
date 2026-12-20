using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Computes minimum interchange costs for every pair of stops across commuter timetable snapshots.
    private static readonly int[] interchange = new int[4096];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var snapshot = 0;
      while (snapshot < 16) {
        var pos = 0;
        while (pos < 4096) {
          var origin = pos / 64;
          var destination = pos % 64;
          var weight = 8192;
          if (origin == destination) {
            weight = 0;
          } else if ((origin * 17 + destination * 31 + snapshot * 13) % 97 < 10) {
            weight = 1 + (pos * 29 + snapshot * 43) % 149;
          } else if (destination == (origin + 1) % 64) {
            weight = 8 + (origin + snapshot) % 23;
          }
          interchange[pos] = weight;
          pos = pos + 1;
        }
        var via = 0;
        while (via < 64) {
          var origin_2 = 0;
          while (origin_2 < 64) {
            var first_leg = interchange[origin_2 * 64 + via];
            var destination_2 = 0;
            while (destination_2 < 64) {
              pos = origin_2 * 64 + destination_2;
              var cost = first_leg + interchange[via * 64 + destination_2];
              if (cost < interchange[pos]) {
                interchange[pos] = cost;
              }
              destination_2 = destination_2 + 1;
            }
            origin_2 = origin_2 + 1;
          }
          via = via + 1;
        }
        pos = 0;
        while (pos < 4096) {
          digest = mix(digest, interchange[pos]);
          pos = pos + 1;
        }
        snapshot = snapshot + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
