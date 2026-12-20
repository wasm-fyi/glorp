using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Lays out variable-width paragraphs using cubic raggedness, break penalties and line reconstruction.
    private static readonly int[] word_width = new int[384];
    private static readonly int[] break_fee = new int[384];
    private static readonly int[] plan_cost = new int[385];
    private static readonly int[] line_stop = new int[384];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var document = 0;
      while (document < 40) {
        var words = 300 + (document * 47) % 85;
        var margin = 92 + document % 41;
        var pos = 0;
        while (pos < words) {
          word_width[pos] = 2 + (pos * 13 + document * 7 + (pos / 11) * 19) % 19;
          break_fee[pos] = (pos * 19 + document * 17) % 79;
          pos = pos + 1;
        }
        plan_cost[words] = 0;
        pos = words;
        while (pos > 0) {
          pos = pos - 1;
          var width = 0;
          var best = 100000000;
          var best_end = pos + 1;
          var next_pos = pos;
          while (next_pos < words && width <= margin) {
            width = width + word_width[next_pos];
            if (width <= margin) {
              var remaining = margin - width;
              var fee = plan_cost[next_pos + 1];
              if (next_pos + 1 < words) {
                fee = fee + remaining * remaining * remaining + break_fee[next_pos];
              }
              if (fee < best) {
                best = fee;
                best_end = next_pos + 1;
              }
            }
            width = width + 2;
            next_pos = next_pos + 1;
          }
          plan_cost[pos] = best;
          line_stop[pos] = best_end;
        }
        digest = mix(digest, plan_cost[0]);
        pos = 0;
        while (pos < words) {
          var next_pos_2 = line_stop[pos];
          digest = mix(digest, next_pos_2 - pos);
          pos = next_pos_2;
        }
        document = document + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
