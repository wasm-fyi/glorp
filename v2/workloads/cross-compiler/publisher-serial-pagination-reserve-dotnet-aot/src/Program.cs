using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Allocates recurring journal advertisements to fixed page sections while balancing late editorial reservations.
    private static readonly int[] occupancy = new int[64];
    private static readonly int[] base_section = new int[64];
    private static readonly int[] revenue = new int[8];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var issue = 0;
      while (issue < 71) {
        var page = 0;
        while (page < 64) {
          base_section[page] = 0;
          occupancy[page] = 0;
          page = page + 1;
        }
        var service = 0;
        while (service < 8) {
          revenue[service] = 0;
          service = service + 1;
        }
        page = 0;
        while (page < 64) {
          base_section[page] = (3 * page + 11 * issue) % 8;
          occupancy[page] = (17 * page + 13 * issue) % 40;
          page = page + 1;
        }
        var job = 0;
        while (job < 243) {
          var section = (job * 67 + 19 * issue) % 8;
          var needed = 7 + (job * 29 + issue * 7) % 37;
          var bid = 47 + (job * 31 + issue * 13) % 204;
          var best = 64;
          var peak = 0;
          page = 0;
          while (page < 64) {
            if (base_section[page] == section && occupancy[page] + needed <= 100 && occupancy[page] >= peak) {
              peak = occupancy[page];
              best = page;
            }
            page = page + 1;
          }
          if (best < 64) {
            occupancy[best] = occupancy[best] + needed;
            revenue[section] = revenue[section] + needed * bid;
          } else {
            revenue[section] = revenue[section] + bid / 3;
          }
          job = job + 1;
        }
        service = 0;
        while (service < 8) {
          digest = mix(digest, revenue[service]);
          service = service + 1;
        }
        issue = issue + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
