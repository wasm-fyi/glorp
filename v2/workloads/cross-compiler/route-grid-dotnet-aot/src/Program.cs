using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Dijkstra routing over a directed cost grid with intermittent blocked roads.
    private static readonly int[] dist = new int[768];
    private static readonly int[] todo = new int[768];
    private static int relax(int here, int there, int weight) {
      if (todo[there] == 0 && dist[here] + weight < dist[there]) {
        dist[there] = dist[here] + weight;
      }
      return 0;
    }
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var source = 0;
      while (source < 8) {
        var i = 0;
        while (i < 768) {
          dist[i] = 100000;
          todo[i] = 0;
          i = i + 1;
        }
        dist[source * 91] = 0;
        var work = 0;
        while (work < 768) {
          var here = -1;
          var best = 100000;
          i = 0;
          while (i < 768) {
            if (todo[i] == 0 && dist[i] < best) {
              here = i;
              best = dist[i];
            }
            i = i + 1;
          }
          if (here < 0) {
            break;
          }
          todo[here] = 1;
          var cost = (here * 97 + source * 11) % 31;
          if (here % 32 != 0 && cost != 5) {
            _ = relax(here, here - 1, cost + 1);
          }
          if (here % 32 != 31 && cost != 7) {
            _ = relax(here, here + 1, cost + 3);
          }
          if (here >= 32 && cost != 11) {
            _ = relax(here, here - 32, (cost * 3) % 19 + 2);
          }
          if (here < 736 && cost != 13) {
            _ = relax(here, here + 32, (cost * 7) % 23 + 1);
          }
          work = work + 1;
        }
        i = 0;
        while (i < 768) {
          digest = mix(digest, dist[i]);
          i = i + 1;
        }
        source = source + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
