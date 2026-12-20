using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Schedules conflicting simulation constraints into independent update batches using greedy incidence coloring.
    private static readonly int[] incident = new int[1536];
    private static readonly int[] incidence_next = new int[3072];
    private static readonly int[] incidence_item = new int[3072];
    private static readonly int[] forbidden = new int[128];
    private static readonly int[] batch_color = new int[1536];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var scene = 0;
      while (scene < 32) {
        var node_id = 0;
        while (node_id < 1536) {
          incident[node_id] = 0;
          node_id = node_id + 1;
        }
        var color = 0;
        while (color < 128) {
          forbidden[color] = 0;
          color = color + 1;
        }
        var edge = 0;
        while (edge < 1536) {
          var first = (edge * 71 + (edge / 11) * 47 + scene * 29) % 1536;
          var second = (first + 1 + (edge * 31 + scene * 17) % 53) % 1536;
          var side_id = 0;
          while (side_id < 2) {
            node_id = first;
            if (side_id == 1) {
              node_id = second;
            }
            var item = incident[node_id];
            while (item > 0) {
              var prev = incidence_item[item - 1];
              color = batch_color[prev];
              forbidden[color] = edge + 1;
              item = incidence_next[item - 1];
            }
            side_id = side_id + 1;
          }
          color = 0;
          while (forbidden[color] == edge + 1) {
            color = color + 1;
          }
          batch_color[edge] = color;
          var fixture_base = 2 * edge;
          incidence_item[fixture_base] = edge;
          incidence_item[fixture_base + 1] = edge;
          incidence_next[fixture_base] = incident[first];
          incidence_next[fixture_base + 1] = incident[second];
          incident[first] = fixture_base + 1;
          incident[second] = fixture_base + 2;
          digest = mix(digest, color);
          edge = edge + 1;
        }
        scene = scene + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
