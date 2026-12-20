using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Builds a suffix automaton for symbolized document blocks and checks streaming substring membership.
    private static readonly int[] trans = new int[24576];
    private static readonly int[] links = new int[3072];
    private static readonly int[] lengths = new int[3072];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var document = 0;
      while (document < 26) {
        var i = 0;
        while (i < 24576) {
          trans[i] = 0;
          i = i + 1;
        }
        links[1] = 0;
        lengths[1] = 0;
        var used = 2;
        var last = 1;
        var pos = 0;
        while (pos < 1440) {
          var symbol = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8;
          var fresh = used;
          used = used + 1;
          lengths[fresh] = lengths[last] + 1;
          var cursor = last;
          var updating = 1;
          while (cursor > 0 && updating > 0) {
            var edge = 8 * cursor + symbol;
            if (trans[edge] == 0) {
              trans[edge] = fresh;
              cursor = links[cursor];
            } else {
              updating = 0;
            }
          }
          if (cursor == 0) {
            links[fresh] = 1;
          } else {
            var target = trans[8 * cursor + symbol];
            if (lengths[cursor] + 1 == lengths[target]) {
              links[fresh] = target;
            } else {
              var copy = used;
              used = used + 1;
              lengths[copy] = lengths[cursor] + 1;
              links[copy] = links[target];
              i = 0;
              while (i < 8) {
                trans[8 * copy + i] = trans[8 * target + i];
                i = i + 1;
              }
              updating = 1;
              while (cursor > 0 && updating > 0) {
                var edge_2 = 8 * cursor + symbol;
                if (trans[edge_2] == target) {
                  trans[edge_2] = copy;
                  cursor = links[cursor];
                } else {
                  updating = 0;
                }
              }
              links[target] = copy;
              links[fresh] = copy;
            }
          }
          last = fresh;
          pos = pos + 1;
        }
        var query_id = 0;
        while (query_id < 512) {
          var origin = (query_id * 71 + document * 29) % 1384;
          var size = 3 + (query_id * 31 + document * 21) % 53;
          var state = 1;
          var matched = 0;
          while (matched < size && state > 0) {
            pos = origin + matched;
            var symbol_2 = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8;
            if (query_id % 3 == 0 && matched == size / 2) {
              symbol_2 = (symbol_2 + 3) % 8;
            }
            state = trans[8 * state + symbol_2];
            if (state > 0) {
              matched = matched + 1;
            }
          }
          digest = mix(digest, matched);
          query_id = query_id + 1;
        }
        document = document + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
