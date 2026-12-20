using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Propagates ternary test patterns across combinational netlists and records changed outputs at successive vectors.
    private static readonly int[] node_a = new int[768];
    private static readonly int[] node_b = new int[768];
    private static readonly int[] gate_kind = new int[768];
    private static readonly int[] levels = new int[768];
    private static readonly int[] previous = new int[768];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var board = 0;
      while (board < 24) {
        var node_id = 0;
        while (node_id < 768) {
          previous[node_id] = 2;
          if (node_id >= 32) {
            node_a[node_id] = (node_id * 17 + (node_id / 31) * 73 + board * 19) % node_id;
            node_b[node_id] = (node_id * 71 + (node_id / 17) * 31 + board * 43) % node_id;
            gate_kind[node_id] = (node_id * 17 + board * 13) % 5;
          }
          node_id = node_id + 1;
        }
        var pattern = 0;
        while (pattern < 96) {
          node_id = 0;
          while (node_id < 32) {
            var seed = (node_id * 13 + pattern * (31 + node_id % 7) + board * 19) % 43;
            levels[node_id] = seed % 2;
            if (seed < 7) {
              levels[node_id] = 2;
            }
            node_id = node_id + 1;
          }
          while (node_id < 768) {
            var i = node_a[node_id];
            var j = node_b[node_id];
            var a = levels[i];
            var b = levels[j];
            var op = gate_kind[node_id];
            var value = 2;
            if (op == 0) {
              if (a == 0 || b == 0) {
                value = 0;
              } else if (a == 1 && b == 1) {
                value = 1;
              }
            } else if (op == 1) {
              if (a == 1 || b == 1) {
                value = 1;
              } else if (a == 0 && b == 0) {
                value = 0;
              }
            } else if (op == 2) {
              if (a < 2 && b < 2) {
                value = (a + b) % 2;
              }
            } else if (op == 3) {
              if (a < 2) {
                value = 1 - a;
              }
            } else {
              if (a == b) {
                value = a;
              }
            }
            levels[node_id] = value;
            if (node_id >= 704 && value != previous[node_id]) {
              digest = mix(digest, node_id * 3 + value);
            }
            previous[node_id] = value;
            node_id = node_id + 1;
          }
          digest = mix(digest, pattern);
          pattern = pattern + 1;
        }
        board = board + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
