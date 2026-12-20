using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Merges independently sorted log runs with a stable tournament tree and aggregates equal timestamp buckets.
    private static readonly int[] run_key = new int[4096];
    private static readonly int[] run_amount = new int[4096];
    private static readonly int[] cursors = new int[16];
    private static readonly int[] winners = new int[32];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var day = 0;
      while (day < 24) {
        var run_id = 0;
        while (run_id < 16) {
          var timestamp = (run_id * 19 + day * 13) % 59;
          var index = 0;
          while (index < 256) {
            timestamp = timestamp + (run_id * 37 + index * 97 + day * 71 + (index / 19) * 13) % 9;
            var offset = run_id * 256 + index;
            run_key[offset] = timestamp;
            run_amount[offset] = (run_id * 19 + index * 23 + day * 17) % 101 + 1;
            index = index + 1;
          }
          cursors[run_id] = 0;
          winners[16 + run_id] = run_id;
          run_id = run_id + 1;
        }
        var node_id = 15;
        while (node_id > 0) {
          var left = winners[2 * node_id];
          var right = winners[2 * node_id + 1];
          var candidate = right;
          if (run_key[256 * left] <= run_key[256 * right]) {
            candidate = left;
          }
          winners[node_id] = candidate;
          node_id = node_id - 1;
        }
        var last_key = 16384;
        var quantity = 0;
        var input_count = 0;
        while (input_count < 4096) {
          run_id = winners[1];
          var cursor = cursors[run_id];
          var offset_2 = run_id * 256 + cursor;
          var key = run_key[offset_2];
          if (key != last_key) {
            if (quantity > 0) {
              digest = mix(digest, last_key);
              digest = mix(digest, quantity);
            }
            last_key = key;
            quantity = 0;
          }
          quantity = quantity + run_amount[offset_2];
          digest = mix(digest, run_id);
          cursors[run_id] = cursor + 1;
          node_id = (16 + run_id) / 2;
          while (node_id > 0) {
            var left_2 = winners[2 * node_id];
            var right_2 = winners[2 * node_id + 1];
            var left_key = 16384;
            var right_key = 16384;
            var front = cursors[left_2];
            if (front < 256) {
              left_key = run_key[256 * left_2 + front];
            }
            front = cursors[right_2];
            if (front < 256) {
              right_key = run_key[256 * right_2 + front];
            }
            var candidate_2 = right_2;
            if (left_key <= right_key) {
              candidate_2 = left_2;
            }
            winners[node_id] = candidate_2;
            node_id = node_id / 2;
          }
          input_count = input_count + 1;
        }
        digest = mix(digest, last_key);
        digest = mix(digest, quantity);
        day = day + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
