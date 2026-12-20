using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Builds a counted radix trie for inventory label collation and answers observed-prefix queries.
    private static readonly int[] children = new int[131072];
    private static readonly int[] counts = new int[8192];
    private static readonly int[] letters = new int[15];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var depot = 0;
      while (depot < 12) {
        var pos = 0;
        while (pos < 131072) {
          children[pos] = 0;
          pos = pos + 1;
        }
        var item = 0;
        var next_node = 1;
        while (item < 512) {
          var length = 5 + (item * 17 + depot) % 8;
          pos = 0;
          while (pos < length) {
            var symbol = ((item / 11) * (pos + 7) * 13 + item * (19 + pos) + depot * 5) % 16;
            if (pos < 3) {
              symbol = ((item / 19) * (pos + 7) + depot * 3) % 16;
            }
            letters[pos] = symbol;
            pos = pos + 1;
          }
          var node_id = 0;
          pos = 0;
          while (pos < length) {
            var edge = node_id * 16 + letters[pos];
            var child = children[edge];
            if (child == 0) {
              child = next_node;
              next_node = next_node + 1;
              children[edge] = child;
              counts[child] = 0;
            }
            counts[child] = counts[child] + 1;
            node_id = child;
            pos = pos + 1;
          }
          node_id = 0;
          pos = 0;
          while (pos < length - 2) {
            node_id = children[node_id * 16 + letters[pos]];
            digest = mix(digest, counts[node_id]);
            pos = pos + 1;
          }
          item = item + 1;
        }
        digest = mix(digest, next_node);
        depot = depot + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
