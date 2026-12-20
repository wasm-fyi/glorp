using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Indexes deterministic gateway prefix tables and resolves destination addresses to the longest installed prefix.
    private static readonly int[] branch_zero = new int[8192];
    private static readonly int[] branch_one = new int[8192];
    private static readonly int[] gateway = new int[8192];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var zone = 0;
      while (zone < 32) {
        var index = 0;
        while (index < 8192) {
          branch_zero[index] = 0;
          branch_one[index] = 0;
          gateway[index] = 0;
          index = index + 1;
        }
        var next_node = 2;
        var entry_id = 0;
        while (entry_id < 432) {
          var address = (entry_id * 9337 + (entry_id / 17) * 9871 + zone * 9677) % 65536;
          var length = 3 + (entry_id * 37 + (entry_id / 23) * 19 + zone * 13) % 14;
          var cursor = 1;
          var power = 32768;
          var depth = 0;
          while (depth < length) {
            var bit = (address / power) % 2;
            var child = branch_zero[cursor];
            if (bit == 1) {
              child = branch_one[cursor];
            }
            if (child == 0) {
              child = next_node;
              next_node = next_node + 1;
              if (bit == 0) {
                branch_zero[cursor] = child;
              } else {
                branch_one[cursor] = child;
              }
            }
            cursor = child;
            power = power / 2;
            depth = depth + 1;
          }
          gateway[cursor] = 1 + (entry_id * 113 + zone * 71) % 251;
          entry_id = entry_id + 1;
        }
        var query_id = 0;
        while (query_id < 3072) {
          var address = (query_id * 9311 + (query_id / 19) * 673 + zone * 397) % 65536;
          var depth = 0;
          var cursor = 1;
          var power = 32768;
          var selected = 0;
          var longest = 0;
          while (cursor > 0 && depth < 16) {
            var bit = (address / power) % 2;
            if (bit == 0) {
              cursor = branch_zero[cursor];
            } else {
              cursor = branch_one[cursor];
            }
            depth = depth + 1;
            if (cursor > 0) {
              if (gateway[cursor] > 0) {
                selected = gateway[cursor];
                longest = depth;
              }
            }
            power = power / 2;
          }
          digest = mix(digest, selected * 32 + longest);
          query_id = query_id + 1;
        }
        zone = zone + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
